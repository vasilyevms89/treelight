#!/usr/bin/env python3
"""
Утилита для стенда TreeLight (протокол docs/PROTOCOL.md).

  python tl_tool.py discover              - поиск: mDNS (если стоит zeroconf) + UDP broadcast
  python tl_tool.py info     <ip>         - версия, имя, максимум светодиодов
  python tl_tool.py state    <ip>         - текущее состояние
  python tl_tool.py set      <ip> <ключ> <значение>   (ключи: power bright leds auto random period
                                                       offon offmin chip order effect)
  python tl_tool.py next     <ip>         - следующий эффект
  python tl_tool.py test     <ip> <0..4>  - 0 цвета, 1 слева направо, 2 снизу вверх, 3 сзади вперёд, 4 вокруг ствола
  python tl_tool.py map      <ip>         - прочитать карту и показать сводку
  python tl_tool.py diag     <ip>         - причина последней перезагрузки, время работы, память (1.4+)
  python tl_tool.py text     <ip> <0..7> [текст]   - прочитать / задать текст бегущей строки (1.5+)
  python tl_tool.py selftest <ip>         - разбор кадров, рассылка, карта, скорость калибровочных команд
  python tl_tool.py calspeed <ip>         - сколько займёт съёмка одного ракурса (без камеры)
  python tl_tool.py wifi     <ip> <ssid> <пароль>   - сменить Wi-Fi гирлянды
  python tl_tool.py ota      <ip> <файл.bin> [пароль]  - обновить прошивку по воздуху (как приложение)
  python tl_tool.py emulate               - эмулятор гирлянды на ПК (проверять приложение без железа)

mDNS: pip install zeroconf
"""
import base64
import json
import socket
import sys
import urllib.error
import urllib.request
import threading
import time

PORT = 8888
SERVICE = "_treelight._tcp.local."
KEYS = dict(power=0, bright=1, leds=2, auto=3, random=4, period=5, offon=6, offmin=7, chip=8, order=9, effect=10)
C_INFO, C_STATE, C_SET, C_NEXT, C_PING, C_WIFI, C_REBOOT, C_DIAG = 1, 2, 3, 4, 5, 6, 7, 8
RESET_REASONS = ['питание', 'аппаратный watchdog', 'исключение', 'программный watchdog',
                 'программная перезагрузка', 'выход из сна', 'кнопка RESET / внешний сброс']
C_EFF_GET, C_EFF_SET, C_EFF_PREVIEW, C_EFF_FAVS, C_TEXT_GET, C_TEXT_SET = 0x10, 0x11, 0x12, 0x13, 0x14, 0x15
# символы шрифта бегущей строки (как make_font.py / font.h)
FONT_CHARSET = ''.join(chr(c) for c in range(32, 127)) + ''.join(chr(c) for c in range(0x410, 0x450)) + 'Ёё№«»—–…°'
C_CAL_BEGIN, C_CAL_SHOW, C_CAL_END, C_MAP_PUT, C_MAP_SAVE, C_MAP_GET, C_MAP_RELOAD, C_TEST = range(0x20, 0x28)


def frame(data):
    data = list(data)
    assert 1 <= len(data) <= 128
    return bytes([0x54, 0x4C, len(data)] + data)


class Conn:
    def __init__(self, ip, timeout=2.0):
        self.s = socket.create_connection((ip, PORT), timeout=timeout)
        self.s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.buf = b""

    def send(self, data):
        self.s.sendall(frame(data))

    def recv(self, timeout=1.0):
        end = time.time() + timeout
        while True:
            i = self.buf.find(b"TL")
            if i >= 0 and len(self.buf) >= i + 3:
                n = self.buf[i + 2]
                if n == 0 or n > 128:
                    self.buf = self.buf[i + 1:]
                    continue
                if len(self.buf) >= i + 3 + n:
                    f = list(self.buf[i + 3:i + 3 + n])
                    self.buf = self.buf[i + 3 + n:]
                    return f
            left = end - time.time()
            if left <= 0:
                return None
            self.s.settimeout(left)
            try:
                ch = self.s.recv(512)
            except socket.timeout:
                return None
            if not ch:
                raise ConnectionError("соединение закрыто")
            self.buf += ch

    def wait(self, cmd, timeout=1.0, match=None):
        end = time.time() + timeout
        while time.time() < end:
            f = self.recv(end - time.time())
            if f and f[0] == cmd and (match is None or match(f)):
                return f
        return None

    def ask(self, data, cmd=None, timeout=1.5, match=None):
        self.send(data)
        return self.wait(cmd if cmd is not None else data[0], timeout, match)

    def close(self):
        self.s.close()


def fmt_state(f):
    return (f"питание={f[1]} яркость={f[2]} светодиодов={f[3] | f[4] << 8} автосмена={f[5]} случайно={f[6]} "
            f"период={f[7]}мин таймер={f[8]}({f[9]}мин) чип={f[10]} порядок={f[11]} эффект={f[12]} "
            f"карта={['нет', 'плоская', 'у стены', 'комната'][f[13]] if f[13] < 4 else f[13]} калибровка={f[14]} просмотр={f[15]}")


def fmt_info(f):
    return (f"{bytes(f[10:]).decode()} прошивка {f[2]}.{f[3]} протокол {f[1]}, до {f[4] | f[5] << 8} светодиодов, "
            f"чипов {f[6]}, эффектов {f[7]}x{f[8]}, {'точка доступа' if f[9] else 'через роутер'}")


# ---------------------------------------------------------------- поиск
def discover():
    found = {}
    try:
        from zeroconf import ServiceBrowser, Zeroconf

        class L:
            def add_service(self, zc, t, name):
                info = zc.get_service_info(t, name, 1500)
                if info:
                    for a in info.parsed_addresses():
                        found[a] = f"mDNS {info.server}"

            def update_service(self, *a):
                pass

            def remove_service(self, *a):
                pass

        zc = Zeroconf()
        t0 = time.time()
        ServiceBrowser(zc, SERVICE, L())
        time.sleep(1.5)
        zc.close()
        print(f"mDNS: найдено {len(found)} за {time.time() - t0:.1f} с")
    except ImportError:
        print("mDNS пропущен (pip install zeroconf)")
    u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    u.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    u.settimeout(0.2)
    u.sendto(b"TL\x00", ("255.255.255.255", PORT))
    t0 = time.time()
    while time.time() - t0 < 1.5:
        try:
            d, a = u.recvfrom(64)
            if d[:3] == b"TL\x00":
                found.setdefault(a[0], f"UDP {d[3:].decode(errors='replace')} за {time.time() - t0:.2f} с")
        except socket.timeout:
            pass
    for ip, how in found.items():
        print(f"  {ip:16} {how}")
    if not found:
        print("  ничего не найдено")


# ---------------------------------------------------------------- проверки
def selftest(ip):
    ok = True

    def check(name, cond):
        nonlocal ok
        ok &= bool(cond)
        print(f"  [{'OK ' if cond else 'ERR'}] {name}")

    c = Conn(ip)
    t0 = time.time()
    check(f"пинг ({(time.time() - t0) * 1000:.0f} мс)", c.ask([C_PING]))
    inf = c.ask([C_INFO])
    check("инфо: " + (fmt_info(inf) if inf else "нет ответа"), inf)
    for b in frame([C_STATE]):
        c.s.sendall(bytes([b]))
        time.sleep(0.01)
    st = c.wait(C_STATE)
    check("кадр по одному байту", st and len(st) >= 16)
    if st:
        print("     " + fmt_state(st))
    c.s.sendall(frame([C_PING]) + frame([C_PING]) + frame([C_STATE]))
    got = [c.recv(1) for _ in range(3)]
    check("три кадра одним пакетом", all(got) and got[2][0] == C_STATE)
    c.s.sendall(b"xxTTL\x00zzTL\xffTL\x01\x05")
    check("ресинхронизация после мусора", c.wait(C_PING))
    bri = st[2] if st else 120
    t0 = time.time()
    for i in range(300):
        c.send([C_SET, 1, (bri + i) % 250 + 5, 0])
    st2 = c.ask([C_SET, 1, bri, 0], C_STATE, 3, match=lambda f: f[2] == bri)
    check(f"флуд 300 команд за {(time.time() - t0) * 1000:.0f} мс, яркость вернулась", st2)
    c2 = Conn(ip)
    c.send([C_SET, 1, bri, 0])
    check("второй клиент получил рассылку состояния", c2.wait(C_STATE, 1.5))
    c2.close()
    fav = c.ask([C_EFF_FAVS])
    check(f"избранное: {fav[1] if fav else '?'} эффектов", fav and len(fav) >= 2 + (fav[1] + 7) // 8)
    e = c.ask([C_EFF_GET, 5], match=lambda f: f[1] == 5)
    check("параметры эффекта 5", e)
    m = c.ask([C_MAP_GET, 0, 0, 40], match=lambda f: f[1] == 0)
    check(f"карта: первые {m[3] if m else 0} точек", m and len(m) == 4 + 3 * m[3])
    c.close()
    print("ИТОГ:", "всё хорошо" if ok else "есть ошибки")


def calspeed(ip):
    """Время команд CAL_SHOW (подтверждение приходит ПОСЛЕ вывода на ленту)."""
    c = Conn(ip)
    st = c.ask([C_STATE])
    n = st[3] | st[4] << 8
    nb = 1
    while (1 << nb) < n:
        nb += 1
    pc = nb + 2
    c.ask([C_CAL_BEGIN, 120])
    times = []
    seq = 0
    for b in range(pc):
        for inv in (0, 1):
            seq = (seq + 1) & 0xFF
            t0 = time.time()
            r = c.ask([C_CAL_SHOW, seq, 2, b, inv, nb], match=lambda f, s=seq: f[1] == s)
            times.append((time.time() - t0) * 1000 if r else None)
    c.ask([C_CAL_END])
    good = [t for t in times if t is not None]
    print(f"{n} светодиодов, {2 * pc} кадров-шаблонов. Подтверждение: среднее {sum(good) / len(good):.0f} мс, макс {max(good):.0f} мс, потеряно {times.count(None)}")
    print(f"Оценка съёмки ракурса (камера 30 к/с, пропуск 2 кадров): ~{(2 + 2 * pc) * (sum(good) / len(good) + 100) / 1000 + 1.5:.0f} с")
    c.close()


def show_map(ip):
    c = Conn(ip)
    st = c.ask([C_STATE])
    n = st[3] | st[4] << 8
    pts = []
    for s in range(0, n, 40):
        cnt = min(40, n - s)
        r = c.ask([C_MAP_GET, s & 0xFF, s >> 8, cnt], match=lambda f, s=s: (f[1] | f[2] << 8) == s)
        for k in range(r[3]):
            pts.append(tuple(r[4 + 3 * k:7 + 3 * k]))
    print(f"режим: {st[13]}, точек: {len(pts)}")
    for axis, name in enumerate("xyz"):
        v = [p[axis] for p in pts]
        print(f"  {name}: {min(v)}..{max(v)}")
    print("  первые:", pts[:6])
    c.close()


# ---------------------------------------------------------------- обновление по воздуху
def ota(ip, path, password="treelight", http_port=80):
    data = open(path, "rb").read()
    if not data or data[0] != 0xE9:
        print("это не прошивка ESP8266 (первый байт должен быть 0xE9)")
        return
    base = f"http://{ip}:{http_port}"
    auth = "Basic " + base64.b64encode(f"admin:{password}".encode()).decode()
    try:
        info = json.load(urllib.request.urlopen(base + "/info", timeout=4))
        print(f"{info['name']}: версия {info['ver']}, свободно под прошивку {info['free'] // 1024} КБ, файл {len(data) // 1024} КБ")
        if len(data) > info['free']:
            print("не хватает места")
            return
    except Exception as e:
        print("не удалось получить /info:", e)
    try:
        r = urllib.request.Request(base + "/update", headers={"Authorization": auth})
        urllib.request.urlopen(r, timeout=4).read()
    except urllib.error.HTTPError as e:
        print("пароль не подходит" if e.code == 401 else f"ошибка {e.code}")
        return
    b = "----treelight%d" % int(time.time() * 1000)
    body = (f"--{b}\r\nContent-Disposition: form-data; name=\"firmware\"; filename=\"firmware.bin\"\r\n"
            f"Content-Type: application/octet-stream\r\n\r\n").encode() + data + f"\r\n--{b}--\r\n".encode()
    r = urllib.request.Request(f"{base}/update?size={len(data)}", data=body, method="POST",
                               headers={"Authorization": auth, "Content-Type": f"multipart/form-data; boundary={b}"})
    t0 = time.time()
    try:
        resp = urllib.request.urlopen(r, timeout=90)
        print(f"готово за {time.time() - t0:.1f} с: {resp.read().decode()} - гирлянда перезагружается")
    except urllib.error.HTTPError as e:
        print(f"не принято ({e.code}): {e.read().decode(errors='replace')}")


# ---------------------------------------------------------------- эмулятор
class Emulator:
    """Ведёт себя как прошивка TreeLight 1.0 (без ленты)."""

    def __init__(self, leds=300):
        self.st = dict(power=1, bright=120, leds=leds, auto=1, random=0, period=2, offon=0, offmin=60, chip=0, order=0, effect=0)
        self.map_mode = 0
        self.xyz = [[128, int(i * 255 / max(1, leds - 1)), 128] for i in range(500)]
        self.effs = [[0, 128, 136] for _ in range(84)]   # без звёздочки, скорость 136 = уровень +8
        # тексты: fav, speed, bg3, fg3, size, символы
        self.texts = [[0, 131, 8, 49, 66, 255, 255, 255, 12, []] for _ in range(8)]
        self.texts[0][9] = [FONT_CHARSET.index(ch) for ch in 'С Новым годом!']
        self.calib = False
        self.started = time.time()
        self.force = None
        self.clients = []
        self.lock = threading.Lock()
        self.paused_until = 0

    def state_frame(self):
        s = self.st
        eff = self.force if self.force is not None else s['effect']
        return [C_STATE, s['power'], s['bright'], s['leds'] & 255, s['leds'] >> 8, s['auto'], s['random'], s['period'],
                s['offon'], s['offmin'], s['chip'], s['order'], eff, self.map_mode, int(self.calib), int(self.force is not None)]

    def broadcast(self, except_cl=None):
        f = frame(self.state_frame())
        for cl in list(self.clients):
            if cl is not except_cl:
                try:
                    cl.sendall(f)
                except OSError:
                    pass

    def text_frame(self, k):
        t = self.texts[k]
        return [C_TEXT_GET, k] + t[:9] + [len(t[9])] + t[9]

    def handle(self, d, cl):
        rep = lambda a: cl.sendall(frame(a))
        c = d[0]
        if c == C_INFO:
            rep([C_INFO, 1, 1, 12, 500 & 255, 500 >> 8, 13, 7, 12, 0] + list(b"treelight-emul"))
        elif c == C_STATE:
            rep(self.state_frame())
        elif c == C_SET and len(d) >= 3:
            key, v = d[1], d[2] | ((d[3] << 8) if len(d) > 3 else 0)
            name = {v_: k for k, v_ in KEYS.items()}.get(key)
            if name:
                self.st[name] = v
                print(f"  {name} = {v}")
                if name == 'chip':
                    threading.Timer(0.5, self.fake_reboot).start()
            rep(self.state_frame())
            self.broadcast(cl)
        elif c == C_NEXT:
            self.force = None
            self.st['effect'] = (self.st['effect'] + 1) % 84
            self.broadcast()
        elif c == C_PING:
            rep([C_PING])
        elif c == C_DIAG:
            up = int(time.time() - self.started)
            rep([C_DIAG, 4, 0] + list(up.to_bytes(4, 'little')) + [0x40, 0x9c, 0x00, 0x7d] + list(b"Software/System restart"))
        elif c in (C_WIFI, C_REBOOT):
            rep([c, 1])
            threading.Timer(0.5, self.fake_reboot).start()
        elif c == C_EFF_GET and len(d) >= 2 and d[1] < 84:
            rep([C_EFF_GET, d[1]] + self.effs[d[1]])
        elif c == C_TEXT_GET and len(d) >= 2 and d[1] < 8:
            rep(self.text_frame(d[1]))
        elif c == C_TEXT_SET and len(d) >= 12 and d[1] < 8:
            n = d[11]
            self.texts[d[1]] = list(d[2:11]) + [list(d[12:12 + n])]
            self.texts[d[1]][8] = 12   # квадратов по высоте (1.10)
            print(f"  текст {d[1]}: «{''.join(FONT_CHARSET[g] for g in d[12:12 + n] if g < len(FONT_CHARSET))}»")
            self.force = 84 + d[1]
            rep(self.text_frame(d[1]))
            self.broadcast()
        elif c == C_EFF_PREVIEW and len(d) >= 2 and 84 <= d[1] < 92:
            self.force = d[1]
            rep(self.text_frame(d[1] - 84))
            self.broadcast()
        elif c in (C_EFF_SET, C_EFF_PREVIEW) and len(d) >= 2 and d[1] < 84:
            if c == C_EFF_SET and len(d) >= 5:
                self.effs[d[1]] = list(d[2:5])
            self.force = d[1]
            rep([C_EFF_GET, d[1]] + self.effs[d[1]])
            self.broadcast()
        elif c == C_EFF_FAVS:
            m = [0] * 11
            for i in range(84):
                if self.effs[i][0]:
                    m[i // 8] |= 1 << (i % 8)
            rep([C_EFF_FAVS, 84] + m)
        elif c == C_CAL_BEGIN:
            self.calib = True
            rep([c])
        elif c == C_CAL_SHOW and len(d) >= 3:
            time.sleep(0.012)  # вывод на ленту 300 светодиодов ~9 мс
            rep([c, d[1]])
        elif c == C_CAL_END:
            self.calib = False
            rep([c])
        elif c == C_MAP_PUT and len(d) >= 5:
            start, cnt = d[2] | d[3] << 8, d[4]
            self.map_mode = d[1]
            for k in range(cnt):
                self.xyz[start + k] = list(d[5 + 3 * k:8 + 3 * k])
            rep([c, d[1], d[2], d[3], cnt])
        elif c == C_MAP_SAVE:
            if len(d) > 1:
                self.map_mode = d[1]
            asp = f", пропорции ёлки {d[2] / 255:.2f}" if len(d) > 2 else ""
            print(f"  карта сохранена, режим {self.map_mode}{asp}")
            rep([c, self.map_mode])
        elif c == C_MAP_GET and len(d) >= 4:
            start, cnt = d[1] | d[2] << 8, min(d[3], 40)
            out = [c, d[1], d[2], cnt]
            for k in range(cnt):
                out += self.xyz[start + k]
            rep(out)
        elif c == C_MAP_RELOAD:
            rep([c])
        elif c == C_TEST and len(d) >= 2:
            print("  тест", ["цвета", "слева направо", "снизу вверх", "сзади вперёд", "вокруг ствола"][min(d[1], 4)])
            rep([c, d[1]])

    def fake_reboot(self):
        with self.lock:
            for cl in self.clients:
                cl.close()
            self.clients.clear()
        self.paused_until = time.time() + 5
        print("  ...перезагрузка (5 с)")

    def tcp_client(self, cl, addr):
        print("TCP подключился", addr)
        buf = b""
        cl.settimeout(30)
        try:
            while True:
                ch = cl.recv(512)
                if not ch:
                    break
                buf += ch
                while True:
                    i = buf.find(b"TL")
                    if i < 0 or len(buf) < i + 3:
                        break
                    n = buf[i + 2]
                    if n == 0 or n > 128:
                        buf = buf[i + 1:]
                        continue
                    if len(buf) < i + 3 + n:
                        break
                    d = list(buf[i + 3:i + 3 + n])
                    buf = buf[i + 3 + n:]
                    self.handle(d, cl)
        except OSError:
            pass
        with self.lock:
            if cl in self.clients:
                self.clients.remove(cl)
        print("TCP отключился", addr)

    def start_http(self):
        """Страницы /info и /update, как у прошивки (порт 80, если занят - 8080)."""
        from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
        emu = self
        good = "Basic " + base64.b64encode(b"admin:treelight").decode()

        class H(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def _send(self, code, text, ctype="text/plain"):
                b = text.encode()
                self.send_response(code)
                self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(b)))
                if code == 401:
                    self.send_header("WWW-Authenticate", 'Basic realm="TreeLight"')
                self.end_headers()
                self.wfile.write(b)

            def do_GET(self):
                if self.path.startswith("/info"):
                    return self._send(200, json.dumps({"name": "treelight-emul", "ver": "1.1", "free": 1019 * 1024}), "application/json")
                if self.path.startswith("/update"):
                    if self.headers.get("Authorization") != good:
                        return self._send(401, "auth")
                    return self._send(200, "<html>update page</html>", "text/html")
                self._send(200, "TreeLight emulator")

            def do_POST(self):
                if not self.path.startswith("/update"):
                    return self._send(404, "")
                n = int(self.headers.get("Content-Length", 0))
                body = self.rfile.read(n)
                if self.headers.get("Authorization") != good:
                    return self._send(401, "auth")
                ct = self.headers.get("Content-Type", "")
                if "boundary=" not in ct:
                    return self._send(500, "нет multipart")
                bnd = ct.split("boundary=")[1].encode()
                part = body.split(b"--" + bnd)[1]
                hdr, _, data = part.partition(b"\r\n\r\n")
                data = data[:-2]  # \r\n перед следующей границей
                if b'filename="' not in hdr or not data or data[0] != 0xE9:
                    return self._send(500, "файл не принят")
                print(f"  OTA: принято {len(data)} байт")
                self._send(200, "OK")
                threading.Timer(0.3, emu.fake_reboot).start()

        for port in (80, 8080):
            try:
                srv = ThreadingHTTPServer(("", port), H)
                threading.Thread(target=srv.serve_forever, daemon=True).start()
                print(f"HTTP (обновление прошивки) на порту {port}")
                return
            except OSError:
                continue

    def run(self):
        self.start_http()
        try:
            from zeroconf import ServiceInfo, Zeroconf
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            try:
                s.connect(("10.255.255.255", 1))
                ip = s.getsockname()[0]
            except OSError:
                ip = "127.0.0.1"
            s.close()
            zc = Zeroconf()
            zc.register_service(ServiceInfo(SERVICE, "treelight-emul." + SERVICE, port=PORT,
                                            addresses=[socket.inet_aton(ip)], server="treelight-emul.local.",
                                            properties={"ver": "1.0"}))
            print("mDNS: treelight-emul на", ip)
        except ImportError:
            print("mDNS не объявлен (pip install zeroconf)")
        u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        u.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        u.bind(("", PORT))

        def udp_loop():
            while True:
                d, a = u.recvfrom(64)
                if d[:3] == b"TL\x00":
                    u.sendto(b"TL\x00treelight-emul", a)
        threading.Thread(target=udp_loop, daemon=True).start()
        srv = socket.socket()
        srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        srv.bind(("", PORT))
        srv.listen(5)
        print(f"Эмулятор TreeLight слушает TCP/UDP {PORT}. Ctrl+C - выход")
        while True:
            cl, addr = srv.accept()
            if time.time() < self.paused_until:
                cl.close()
                continue
            cl.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            with self.lock:
                self.clients.append(cl)
            threading.Thread(target=self.tcp_client, args=(cl, addr), daemon=True).start()


def main():
    a = sys.argv[1:]
    if not a:
        print(__doc__)
        return
    cmd = a[0]
    if cmd == "discover":
        return discover()
    if cmd == "emulate":
        return Emulator().run()
    if cmd == "selftest":
        return selftest(a[1])
    if cmd == "calspeed":
        return calspeed(a[1])
    if cmd == "map":
        return show_map(a[1])
    if cmd == "ota":
        port = 80
        ip = a[1]
        if ":" in ip:
            ip, port = ip.split(":")[0], int(ip.split(":")[1])
        return ota(ip, a[2], a[3] if len(a) > 3 else "treelight", port)
    c = Conn(a[1])
    if cmd == "info":
        f = c.ask([C_INFO])
        print(fmt_info(f) if f else "нет ответа")
    elif cmd == "state":
        f = c.ask([C_STATE])
        print(fmt_state(f) if f else "нет ответа")
    elif cmd == "set":
        v = int(a[3])
        f = c.ask([C_SET, KEYS[a[2]], v & 255, v >> 8], C_STATE)
        print(fmt_state(f) if f else "нет ответа")
    elif cmd == "next":
        c.send([C_NEXT])
        f = c.wait(C_STATE)
        print(fmt_state(f) if f else "нет ответа")
    elif cmd == "diag":
        f = c.ask([C_DIAG])
        if not f or len(f) < 11:
            print("нет ответа (нужна прошивка 1.4+)")
        else:
            r = f[1]
            up = int.from_bytes(bytes(f[3:7]), 'little')
            print(f"причина последнего запуска: {RESET_REASONS[r] if r < len(RESET_REASONS) else r} ({bytes(f[11:]).decode(errors='replace')})"
                  + (f", exccause {f[2]}" if r == 2 else ""))
            print(f"работает: {up // 3600} ч {up // 60 % 60} мин {up % 60} с; свободно RAM {f[7] | f[8] << 8} Б, крупнейший блок {f[9] | f[10] << 8} Б")
    elif cmd == "text":
        k = int(a[2])
        if len(a) > 3:
            g = [FONT_CHARSET.index(ch) for ch in a[3] if ch in FONT_CHARSET][:48]
            f = c.ask([C_TEXT_SET, k, 1, 131, 8, 49, 66, 255, 255, 255, 0, len(g)] + g, C_TEXT_GET)
        else:
            f = c.ask([C_TEXT_GET, k])
        if not f or len(f) < 12:
            print("нет ответа (нужна прошивка 1.5+)")
        else:
            print(f"текст {f[1]}: «{''.join(FONT_CHARSET[g] for g in f[12:12 + f[11]])}», звёздочка {f[2]}, скорость {f[3] - 128}, "
                  f"фон #{f[4]:02X}{f[5]:02X}{f[6]:02X}, буквы #{f[7]:02X}{f[8]:02X}{f[9]:02X}, ламп по высоте {f[10]}")
    elif cmd == "test":
        print(c.ask([C_TEST, int(a[2])]))
    elif cmd == "wifi":
        s, p = a[2].encode(), a[3].encode()
        print(c.ask([C_WIFI, len(s), *s, len(p), *p, 0]))
    c.close()


if __name__ == "__main__":
    main()
