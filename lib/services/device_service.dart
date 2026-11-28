// Связь с гирляндой TreeLight: поиск, TCP-соединение, команды, состояние.
//
// Поиск (параллельно):
//   1) сразу TCP к последнему устройству (обычно мгновенно);
//   2) mDNS "_treelight._tcp";
//   3) если mDNS ничего не нашёл - UDP broadcast "TL\0";
//   4) если телефон в сети гирлянды (192.168.4.x) - сразу 192.168.4.1.
// Соединение держится пингом раз в 5 с; при обрыве - автопереподключение,
// а если роутер выдал гирлянде новый IP - поиск по имени.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show min;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:multicast_dns/multicast_dns.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/protocol.dart';

class FoundDevice {
  final String ip;
  final String? name;
  const FoundDevice(this.ip, this.name);
  String get title => name ?? ip;
}

enum LinkState { idle, searching, connecting, connected, lost }

class DeviceService extends ChangeNotifier with WidgetsBindingObserver {
  static const _prefIp = 'tl_ip';
  static const _prefName = 'tl_name';
  static const _prefOtaPass = 'tl_ota_pass';
  static const defaultOtaPass = 'treelight';
  static const _connectTimeout = Duration(milliseconds: 1500);
  static const _pingPeriod = Duration(seconds: 5);
  static const _deadTimeout = Duration(seconds: 12);
  static const _throttle = Duration(milliseconds: 40);
  static const MethodChannel _mc = MethodChannel('treelight/multicast');

  // ---------- подключение ----------
  final List<FoundDevice> devices = [];
  String? currentIp;
  String? _savedName;
  bool searching = false;
  bool connecting = false;
  bool connected = false;
  bool rebooting = false; // после смены чипа / Wi-Fi
  bool everConnected = false;
  bool updating = false; // идёт загрузка прошивки - гирлянда не отвечает на пинг, это нормально

  Socket? _socket;
  int _gen = 0;
  final FrameParser _parser = FrameParser();
  DateTime _lastRx = DateTime.now();
  Timer? _pingTimer, _reconnectTimer;
  int _attempts = 0;
  int _mdnsFound = 0;
  bool _disposed = false, _background = false, _initDone = false;
  final Map<String, List<int>> _pending = {};
  final Map<String, Timer> _throttleTimers = {};
  final List<_Waiter> _waiters = [];

  // ---------- данные устройства ----------
  DeviceInfo? info;
  DeviceState state = const DeviceState();
  final Map<int, EffectParams> effects = {};
  /// Бегущая строка: тексты по номеру слота (прошивка 1.5+).
  final Map<int, TextParams> texts = {};

  // ---------- совместимость ----------
  /// Версия протокола, которую понимает приложение.
  static const int appProto = 1;
  /// Последняя прошивка, которую знает приложение (лежит в архиве с приложением).
  static const (int, int) latestFirmware = (1, 12);

  int _ver(int a, int b) => a * 1000 + b;
  int get _fw => info == null ? 0 : _ver(info!.verMajor, info!.verMinor);
  bool fwAtLeast(int major, int minor) => _fw >= _ver(major, minor);
  /// Протокол другой - управлять нельзя, только обновить прошивку (или приложение).
  bool get protoMismatch => info != null && info!.proto != appProto;
  /// Прошивка старее той, что идёт с приложением.
  bool get firmwareOutdated => info != null && !protoMismatch && _fw < _ver(latestFirmware.$1, latestFirmware.$2);
  /// Прошивка новее приложения.
  bool get firmwareNewer => info != null && !protoMismatch && _fw > _ver(latestFirmware.$1, latestFirmware.$2);
  bool get hasDiag => fwAtLeast(1, 4);
  bool get hasText => fwAtLeast(1, 5);
  List<bool> favorites = [];
  String? lastError;

  DeviceService() {
    WidgetsBinding.instance.addObserver(this);
  }

  LinkState get link {
    if (connected) return LinkState.connected;
    if (connecting) return LinkState.connecting;
    if (searching) return LinkState.searching;
    return everConnected ? LinkState.lost : LinkState.idle;
  }

  String get deviceTitle => info?.name ?? currentIp ?? 'TreeLight';

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void clearError() {
    lastError = null;
    _notify();
  }

  // ======================================================================
  //                                ПОИСК
  // ======================================================================

  Future<void> init() async {
    if (_initDone) return;
    _initDone = true;
    final prefs = await SharedPreferences.getInstance();
    currentIp = prefs.getString(_prefIp);
    _savedName = prefs.getString(_prefName);
    await search();
  }

  Future<void> search() async {
    if (searching || _disposed) return;
    searching = true;
    _mdnsFound = 0;
    devices.removeWhere((d) => !(connected && d.ip == currentIp));
    _notify();
    final tasks = <Future<void>>[];
    final saved = currentIp;
    if (saved != null && !(connected)) tasks.add(_tryDirect(saved));
    tasks.add(_tryApMode());
    tasks.add(_searchMdns());
    tasks.add(_searchUdp());
    await Future.wait(tasks.map((f) => f.catchError((Object e) {
          debugPrint('search: $e');
        })));
    searching = false;
    if (!connected && !connecting && devices.isNotEmpty) {
      await select(_pickBest());
    }
    _notify();
  }

  String _pickBest() {
    for (final d in devices) {
      if (d.ip == currentIp) return d.ip;
    }
    for (final d in devices) {
      if (_savedName != null && d.name == _savedName) return d.ip;
    }
    return devices.first.ip;
  }

  void _addDevice(String ip, {String? name}) {
    if (_disposed) return;
    final i = devices.indexWhere((d) => d.ip == ip);
    if (i < 0) {
      devices.add(FoundDevice(ip, name));
    } else if (name != null && devices[i].name == null) {
      devices[i] = FoundDevice(ip, name);
    }
    if (!connected && !connecting) {
      final mine = ip == currentIp || (name != null && name == _savedName);
      if (mine) select(ip);
    }
    _notify();
  }

  Future<void> _tryDirect(String ip) async {
    if (await _connect(ip)) _addDevice(ip, name: info?.name);
  }

  /// Телефон подключён к точке доступа гирлянды.
  Future<void> _tryApMode() async {
    final local = await _localIPv4();
    if (local != null && local.startsWith('192.168.4.') && currentIp != '192.168.4.1') {
      if (!connected && !connecting && await _connect('192.168.4.1')) {
        _addDevice('192.168.4.1', name: info?.name);
      }
    }
  }

  Future<void> _searchMdns() async {
    await _multicastLock(true);
    final client = MDnsClient(rawDatagramSocketFactory: (dynamic host, int port,
        {bool reuseAddress = true, bool reusePort = false, int ttl = 1}) {
      return RawDatagramSocket.bind(host, port, reuseAddress: true, reusePort: false, ttl: ttl);
    });
    try {
      await client.start();
      await for (final PtrResourceRecord ptr in client.lookup<PtrResourceRecord>(
          ResourceRecordQuery.serverPointer(tlMdnsService),
          timeout: const Duration(milliseconds: 1500))) {
        await for (final SrvResourceRecord srv in client.lookup<SrvResourceRecord>(
            ResourceRecordQuery.service(ptr.domainName),
            timeout: const Duration(seconds: 1))) {
          final name = srv.target.endsWith('.local') ? srv.target.substring(0, srv.target.length - 6) : srv.target;
          await for (final IPAddressResourceRecord a in client.lookup<IPAddressResourceRecord>(
              ResourceRecordQuery.addressIPv4(srv.target),
              timeout: const Duration(seconds: 1))) {
            _mdnsFound++;
            _addDevice(a.address.address, name: name);
          }
        }
      }
    } catch (e) {
      debugPrint('mDNS: $e');
    } finally {
      client.stop();
      await _multicastLock(false);
    }
  }

  Future<void> _multicastLock(bool on) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _mc.invokeMethod(on ? 'acquire' : 'release');
    } catch (_) {}
  }

  /// Запасной поиск broadcast - только если mDNS ничего не нашёл.
  Future<void> _searchUdp() async {
    await Future.delayed(const Duration(milliseconds: 700));
    if (_mdnsFound > 0 || _disposed) return;
    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;
      final s = sock;
      s.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final d = s.receive();
        if (d != null && d.data.length >= 3 && d.data[0] == 0x54 && d.data[1] == 0x4C && d.data[2] == 0) {
          _addDevice(d.address.address, name: d.data.length > 3 ? String.fromCharCodes(d.data.sublist(3)) : null);
        }
      });
      final targets = <String>{'255.255.255.255'};
      final local = await _localIPv4();
      if (local != null) {
        final p = local.split('.');
        targets.add('${p[0]}.${p[1]}.${p[2]}.255'); // маска /24 - самая частая
      }
      for (final t in targets) {
        try {
          s.send([0x54, 0x4C, 0], InternetAddress(t), tlPort);
        } catch (_) {}
      }
      await Future.delayed(const Duration(milliseconds: 1200));
    } finally {
      sock?.close();
    }
  }

  /// IPv4 Wi-Fi интерфейса (а не мобильной сети).
  Future<String?> _localIPv4() async {
    try {
      final list = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
      NetworkInterface? pick;
      for (final i in list) {
        final n = i.name.toLowerCase();
        if (n.startsWith('wlan') || n.startsWith('wl') || n.startsWith('en') || n.contains('wi-fi') || n.contains('wifi') || n.contains('беспровод')) {
          pick = i;
          break;
        }
      }
      pick ??= list.isNotEmpty ? list.first : null;
      return (pick == null || pick.addresses.isEmpty) ? null : pick.addresses.first.address;
    } catch (_) {
      return null;
    }
  }

  // ======================================================================
  //                              ПОДКЛЮЧЕНИЕ
  // ======================================================================

  /// Выбрать устройство и подключиться (с запоминанием).
  Future<void> select(String ip) async {
    currentIp = ip;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefIp, ip);
    if (!(connected && _socket?.remoteAddress.address == ip)) await _connect(ip);
  }

  /// Подключиться по IP, введённому вручную.
  Future<bool> connectManual(String ip) async {
    final ok = await _connect(ip.trim());
    if (ok) {
      _addDevice(ip.trim(), name: info?.name);
      await select(ip.trim());
    }
    return ok;
  }

  Future<void> forget() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefIp);
    await prefs.remove(_prefName);
    currentIp = null;
    _savedName = null;
    _close();
    devices.clear();
    everConnected = false;
    _notify();
  }

  Future<bool> _connect(String ip) async {
    if (_disposed) return false;
    final gen = ++_gen;
    _close();
    connecting = true;
    _notify();
    try {
      final s = await Socket.connect(ip, tlPort, timeout: _connectTimeout);
      if (gen != _gen || _disposed) {
        s.destroy();
        return false;
      }
      s.setOption(SocketOption.tcpNoDelay, true);
      _socket = s;
      currentIp ??= ip;
      connected = true;
      connecting = false;
      everConnected = true;
      _parser.clear();
      _lastRx = DateTime.now();
      _attempts = 0;
      _reconnectTimer?.cancel();
      s.listen(_onData, onError: (Object e) => _onClosed(s), onDone: () => _onClosed(s), cancelOnError: true);
      _startPing();
      // знакомимся: инфо, состояние, избранное
      final inf = await request([Cmd.info], Cmd.info);
      if (inf != null) {
        info = DeviceInfo.parse(inf);
        if (info != null) {
          _savedName = info!.name;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_prefName, info!.name);
          await prefs.setString(_prefIp, ip);
        }
      }
      rebooting = false;
      texts.clear();
      if (!protoMismatch) {
        send([Cmd.state]);
        send([Cmd.effFavs]);
        if (hasText) {
          for (var i = 0; i < textSlots; i++) {
            send([Cmd.textGet, i]);
          }
        }
      }
      _notify();
      return true;
    } catch (e) {
      debugPrint('connect $ip: $e');
      if (gen == _gen && !_disposed) {
        connecting = false;
        _notify();
      }
      return false;
    }
  }

  void _close() {
    _pingTimer?.cancel();
    final s = _socket;
    _socket = null;
    connected = false;
    for (final w in _waiters) {
      if (!w.c.isCompleted) w.c.complete(null);
    }
    _waiters.clear();
    s?.destroy();
  }

  void _onClosed(Socket s) {
    if (!identical(s, _socket)) return;
    _close();
    _notify();
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_disposed || _background || currentIp == null) return;
    _reconnectTimer?.cancel();
    _attempts++;
    if (rebooting && _attempts > 25) rebooting = false;
    final sec = rebooting ? 1 : (1 << min(_attempts - 1, 3));
    _reconnectTimer = Timer(Duration(seconds: sec), () async {
      if (connected || connecting || _disposed || _background) return;
      if (!rebooting && _attempts % 3 == 0) {
        await search(); // вдруг роутер выдал новый IP
      } else if (currentIp != null) {
        await _connect(currentIp!);
      }
      if (!connected) _scheduleReconnect();
    });
  }

  void _startPing() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(_pingPeriod, (_) {
      final s = _socket;
      if (s == null) return;
      if (updating) return;
      if (DateTime.now().difference(_lastRx) > _deadTimeout) {
        _onClosed(s);
        return;
      }
      send([Cmd.ping]);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _background = true;
    } else if (state == AppLifecycleState.resumed) {
      _background = false;
      if (currentIp == null) return;
      if (!connected && !connecting) {
        _attempts = 0;
        _connect(currentIp!);
      } else if (connected && DateTime.now().difference(_lastRx) > _pingPeriod) {
        _connect(currentIp!); // сокет мог тихо умереть во сне
      } else if (connected) {
        send([Cmd.state]);
      }
    }
  }

  // ======================================================================
  //                           ПРИЁМ / ПЕРЕДАЧА
  // ======================================================================

  void _onData(Uint8List chunk) {
    for (final f in _parser.add(chunk)) {
      _lastRx = DateTime.now();
      _handle(f);
    }
  }

  void _handle(List<int> d) {
    // ждущие запросы
    for (final w in List.of(_waiters)) {
      if (w.match(d)) {
        _waiters.remove(w);
        if (!w.c.isCompleted) w.c.complete(d);
        break;
      }
    }
    switch (d[0]) {
      case Cmd.state:
        final s = DeviceState.parse(d);
        if (s != null) {
          state = s;
          _notify();
        }
      case Cmd.effGet:
        final e = EffectParams.parse(d);
        if (e != null) {
          effects[e.index] = e;
          if (e.index < favorites.length) favorites[e.index] = e.fav;
          _notify();
        }
      case Cmd.textGet:
        final t = TextParams.parse(d);
        if (t != null) {
          texts[t.index] = t;
          _notify();
        }
      case Cmd.effFavs:
        if (d.length >= 2) {
          final n = d[1];
          favorites = [for (var i = 0; i < n; i++) 2 + i ~/ 8 < d.length && (d[2 + i ~/ 8] >> (i % 8)) & 1 == 1];
          _notify();
        }
      case Cmd.wifiSet:
      case Cmd.reboot:
        rebooting = true;
        _attempts = 0;
        _notify();
    }
  }

  /// Отправить команду без ожидания ответа.
  bool send(List<int> data) {
    final s = _socket;
    if (s == null || !connected) return false;
    try {
      s.add(encodeFrame(data));
      return true;
    } catch (e) {
      debugPrint('send: $e');
      return false;
    }
  }

  /// Отправить и дождаться ответа с кодом [cmd] (и подходящего под [match]).
  Future<List<int>?> request(List<int> data, int cmd,
      {bool Function(List<int>)? match, Duration timeout = const Duration(seconds: 2)}) async {
    final w = _Waiter((d) => d.isNotEmpty && d[0] == cmd && (match == null || match(d)));
    _waiters.add(w);
    if (!send(data)) {
      _waiters.remove(w);
      return null;
    }
    final r = await w.c.future.timeout(timeout, onTimeout: () => null);
    _waiters.remove(w);
    return r;
  }

  void _sendThrottled(String key, List<int> data) {
    if (_throttleTimers[key]?.isActive ?? false) {
      _pending[key] = data;
      return;
    }
    send(data);
    _throttleTimers[key] = Timer(_throttle, () {
      final p = _pending.remove(key);
      if (p != null) _sendThrottled(key, p);
    });
  }

  // ======================================================================
  //                              КОМАНДЫ
  // ======================================================================

  void setValue(int key, int value, {bool throttle = false}) {
    final data = [Cmd.setValue, key, value & 0xFF, (value >> 8) & 0xFF];
    if (throttle) {
      _sendThrottled('set$key', data);
    } else {
      send(data);
    }
  }

  void setPower(bool on) {
    state = state.copyWith(power: on);
    setValue(SetKey.power, on ? 1 : 0);
    _notify();
  }

  void setBright(int v) {
    state = state.copyWith(bright: v);
    setValue(SetKey.bright, v, throttle: true);
    _notify();
  }

  void setLedCount(int v) {
    final m = info?.ledMax ?? 500;
    v = v.clamp(1, m);
    state = state.copyWith(ledCount: v);
    setValue(SetKey.ledCount, v);
    _notify();
  }

  void setAuto(bool v) {
    state = state.copyWith(autoSwitch: v);
    setValue(SetKey.auto, v ? 1 : 0);
    _notify();
  }

  void setRandom(bool v) {
    state = state.copyWith(random: v);
    setValue(SetKey.random, v ? 1 : 0);
    _notify();
  }

  void setPeriod(int v) {
    state = state.copyWith(period: v);
    setValue(SetKey.period, v);
    _notify();
  }

  void setOffTimer(bool on, int minutes) {
    state = state.copyWith(offOn: on, offMin: minutes);
    setValue(SetKey.offMin, minutes);
    setValue(SetKey.offOn, on ? 1 : 0);
    _notify();
  }

  void setChip(int chip) {
    rebooting = true;
    _attempts = 0;
    setValue(SetKey.chip, chip);
    _notify();
  }

  void setOrder(int order) {
    state = state.copyWith(order: order);
    setValue(SetKey.order, order);
    _notify();
  }

  void nextEffect() => send([Cmd.next]);

  void makeCurrent(int effect) {
    state = state.copyWith(effect: effect);
    setValue(SetKey.effect, effect);
    _notify();
  }

  Future<EffectParams?> loadEffect(int i) async {
    final d = await request([Cmd.effGet, i], Cmd.effGet, match: (d) => d.length > 1 && d[1] == i);
    return d == null ? null : EffectParams.parse(d);
  }

  void previewEffect(int i) => send([Cmd.effPreview, i]);

  void saveEffect(EffectParams e, {bool throttle = false}) {
    effects[e.index] = e;
    if (e.index < favorites.length) favorites[e.index] = e.fav;
    final data = [Cmd.effSet, e.index, e.fav ? 1 : 0, e.scale, e.speed];
    if (throttle) {
      _sendThrottled('eff', data);
    } else {
      send(data);
    }
    _notify();
  }

  // ---------- бегущая строка ----------
  static const int textSlots = 8;
  static const int textLen = 48;

  /// Ламп по высоте ёлки для бегущей строки: прошивка считает по карте.
  int get textRows {
    for (final t in texts.values) {
      if (t.rows >= 8) return t.rows;
    }
    return 16;
  }

  /// Сохранить текст; гирлянда сразу покажет его на минуту.
  void saveText(TextParams t, {bool throttle = false}) {
    texts[t.index] = t;
    if (throttle) {
      _sendThrottled('text', t.encode());
    } else {
      send(t.encode());
    }
    _notify();
  }

  /// Диагностика (прошивка 1.4+): причина последней перезагрузки. null - старая прошивка или нет связи.
  Future<DeviceDiag?> loadDiag() async {
    if (!hasDiag) return null;
    final d = await request([Cmd.diag], Cmd.diag, timeout: const Duration(seconds: 2));
    return d == null ? null : DeviceDiag.parse(d);
  }

  void runTest(int kind) => send([Cmd.test, kind]);

  /// Отправить настройки Wi-Fi. Гирлянда перезагрузится.
  Future<bool> setWifi(String ssid, String pass, {bool apMode = false}) async {
    final s = ssid.codeUnits, p = pass.codeUnits;
    if (s.length > 32 || p.length > 64) return false;
    final r = await request([Cmd.wifiSet, s.length, ...s, p.length, ...p, apMode ? 1 : 0], Cmd.wifiSet);
    return r != null;
  }

  // ---------- калибровка и карта ----------
  int _seq = 0;

  Future<bool> calBegin(int bright) async => await request([Cmd.calBegin, bright], Cmd.calBegin) != null;

  /// Показать кадр калибровки и дождаться, пока лента его выведет.
  Future<bool> calShow(int mode, [int a = 0, int b = 0, int c = 0]) async {
    final seq = _seq = (_seq + 1) & 0xFF;
    final r = await request([Cmd.calShow, seq, mode, a, b, c], Cmd.calShow,
        match: (d) => d.length > 1 && d[1] == seq, timeout: const Duration(seconds: 3));
    return r != null;
  }

  Future<void> calEnd() async => request([Cmd.calEnd], Cmd.calEnd);

  /// Загрузить карту в гирлянду (в RAM). Сохранить - [saveMap].
  Future<bool> putMap(List<List<int>> map, int mode) async {
    const chunk = 40;
    for (var start = 0; start < map.length; start += chunk) {
      final cnt = min(chunk, map.length - start);
      final data = <int>[Cmd.mapPut, mode, start & 0xFF, start >> 8, cnt];
      for (var k = 0; k < cnt; k++) {
        data.addAll(map[start + k]);
      }
      final r = await request(data, Cmd.mapPut, match: (d) => d.length > 3 && (d[2] | (d[3] << 8)) == start);
      if (r == null) return false;
    }
    return true;
  }

  /// [aspect] - полуширина основания ёлки / высота (для спирали под 45°).
  Future<bool> saveMap(int mode, {double? aspect}) async {
    final r = await request([Cmd.mapSave, mode, if (aspect != null) (aspect * 255).round().clamp(10, 255)], Cmd.mapSave);
    if (r != null) send([Cmd.state]);
    return r != null;
  }

  Future<void> reloadMap() async => request([Cmd.mapReload], Cmd.mapReload);

  /// Прочитать карту из гирлянды.
  Future<List<List<int>>?> readMap() async {
    final n = state.ledCount;
    final out = <List<int>>[];
    for (var start = 0; start < n; start += 40) {
      final cnt = min(40, n - start);
      final r = await request([Cmd.mapGet, start & 0xFF, start >> 8, cnt], Cmd.mapGet,
          match: (d) => d.length > 3 && (d[1] | (d[2] << 8)) == start);
      if (r == null) return null;
      for (var k = 0; k < r[3]; k++) {
        out.add([r[4 + k * 3], r[5 + k * 3], r[6 + k * 3]]);
      }
    }
    return out;
  }

  // ======================================================================
  //                       ОБНОВЛЕНИЕ ПРОШИВКИ (HTTP /update)
  // ======================================================================

  Future<String> loadOtaPassword() async =>
      (await SharedPreferences.getInstance()).getString(_prefOtaPass) ?? defaultOtaPass;

  Future<void> saveOtaPassword(String p) async =>
      (await SharedPreferences.getInstance()).setString(_prefOtaPass, p);

  String _auth(String pass) => 'Basic ${base64Encode(utf8.encode('admin:$pass'))}';

  /// Свободное место под прошивку (байт) или null, если не удалось узнать.
  Future<int?> firmwareSpace() async {
    final ip = currentIp;
    if (ip == null) return null;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(Uri.parse('http://$ip/info'));
      final resp = await req.close().timeout(const Duration(seconds: 4));
      final j = jsonDecode(await resp.transform(utf8.decoder).join()) as Map<String, dynamic>;
      return (j['free'] as num?)?.toInt();
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Проверка пароля обновления: true - подходит.
  Future<bool> checkOtaPassword(String pass) async {
    final ip = currentIp;
    if (ip == null) return false;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(Uri.parse('http://$ip/update'));
      req.headers.set(HttpHeaders.authorizationHeader, _auth(pass));
      final resp = await req.close().timeout(const Duration(seconds: 4));
      await resp.drain<void>();
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// Загрузить прошивку. null - успех (гирлянда перезагружается), иначе текст ошибки.
  Future<String?> uploadFirmware(Uint8List bin, String pass, void Function(double) onProgress) async {
    final ip = currentIp;
    if (ip == null) return 'Нет подключения к гирлянде';
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    updating = true;
    _notify();
    try {
      final req = await client.postUrl(Uri.parse('http://$ip/update?size=${bin.length}'));
      final boundary = '----treelight${DateTime.now().millisecondsSinceEpoch}';
      req.headers.set(HttpHeaders.contentTypeHeader, 'multipart/form-data; boundary=$boundary');
      req.headers.set(HttpHeaders.authorizationHeader, _auth(pass));
      final head = utf8.encode('--$boundary\r\n'
          'Content-Disposition: form-data; name="firmware"; filename="firmware.bin"\r\n'
          'Content-Type: application/octet-stream\r\n\r\n');
      final tail = utf8.encode('\r\n--$boundary--\r\n');
      req.contentLength = head.length + bin.length + tail.length;
      req.add(head);
      const chunk = 4096;
      for (var o = 0; o < bin.length; o += chunk) {
        req.add(bin.sublist(o, min(o + chunk, bin.length)));
        await req.flush();
        onProgress((o + chunk).clamp(0, bin.length) / bin.length);
      }
      req.add(tail);
      final resp = await req.close().timeout(const Duration(seconds: 60));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode == 200) {
        rebooting = true;
        _attempts = 0;
        return null;
      }
      if (resp.statusCode == 401) return 'Неверный пароль обновления';
      return 'Гирлянда не приняла файл: $body';
    } catch (e) {
      return 'Связь прервалась: $e';
    } finally {
      updating = false;
      client.close(force: true);
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _reconnectTimer?.cancel();
    for (final t in _throttleTimers.values) {
      t.cancel();
    }
    _close();
    super.dispose();
  }
}

class _Waiter {
  final bool Function(List<int>) match;
  final Completer<List<int>?> c = Completer();
  _Waiter(this.match);
}
