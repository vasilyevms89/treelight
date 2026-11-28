// ================== СЕТЬ: TCP-сервер, UDP-поиск, mDNS ==================
#define TL_TCP_TIMEOUT 30000ul   // приложение шлёт пинг раз в 5 с

struct TcpSlot {
  WiFiClient cl;
  byte buf[TL_MAX_PAYLOAD];
  byte len, need, state;   // state: 0 'T', 1 'L', 2 LEN, 3 DATA
  uint32_t last;
};
TcpSlot tcp[TL_TCP_CLIENTS];
WiFiClient* replyCl = nullptr;     // кому отвечать на текущую команду
bool netStarted = false;

void startNetwork() {
  if (netStarted) return;
  netStarted = true;
  server.begin();
  server.setNoDelay(true);
  udp.begin(TL_PORT);
  if (MDNS.begin(tlName)) {
    MDNS.addService("treelight", "tcp", TL_PORT);
    char ver[8];
    sprintf(ver, "%d.%d", TL_VERSION_MAJOR, TL_VERSION_MINOR);
    MDNS.addServiceTxt("treelight", "tcp", "ver", ver);
  }
  startArduinoOTA();   // ota.ino
  startWeb();          // ota.ino: страница /update (в режиме первой настройки уже создана)
}

void tcpCloseAll() {
  for (byte i = 0; i < TL_TCP_CLIENTS; i++) tcp[i].cl.stop();
}

void sendFrame(WiFiClient* c, const byte* data, byte size) {
  if (!c || !c->connected()) return;
  byte hdr[3] = {'T', 'L', size};
  // одним буфером - уходит одним сегментом
  static byte frame[3 + TL_MAX_PAYLOAD];
  memcpy(frame, hdr, 3);
  memcpy(frame + 3, data, size);
  c->write(frame, size + 3);
}

// ответ на текущую команду (TCP-клиенту, от которого она пришла)
void reply(const byte* data, byte size) {
  if (replyCl) sendFrame(replyCl, data, size);
}

// текущее состояние (CMD_STATE)
byte fillState(byte* a) {
  a[0] = CMD_STATE;
  a[1] = cfg.power;
  a[2] = cfg.bright;
  a[3] = cfg.ledCount & 0xFF;
  a[4] = cfg.ledCount >> 8;
  a[5] = cfg.autoCh;
  a[6] = cfg.rndCh;
  a[7] = cfg.prdCh;
  a[8] = cfg.offOn;
  a[9] = cfg.offMin;
  a[10] = cfg.chip;
  a[11] = cfg.order;
  a[12] = forceTmr.state() ? forceEff : cfg.curEff;
  a[13] = map3d.mode;
  a[14] = calibF;
  a[15] = forceTmr.state();
  return 16;
}

// разослать состояние всем, кроме except (обычно - кроме того, кто его поменял:
// чтобы не дёргать слайдер у него под пальцем)
void notifyState(WiFiClient* except) {
  byte a[16];
  byte n = fillState(a);
  for (byte i = 0; i < TL_TCP_CLIENTS; i++) {
    if (&tcp[i].cl == except) continue;
    if (tcp[i].cl.connected()) sendFrame(&tcp[i].cl, a, n);
  }
}

void networkTick() {
  udpTick();
  tcpTick();
  ArduinoOTA.handle();
  if (web) web->handleClient();
}

// UDP: только поиск. Запрос "TL" 0x00 -> ответ "TL" 0x00 + имя
void udpTick() {
  int n = udp.parsePacket();
  if (!n) return;
  byte b[8];
  int r = udp.read(b, sizeof(b));
  if (r >= 3 && b[0] == 'T' && b[1] == 'L' && b[2] == 0) {
    udp.beginPacket(udp.remoteIP(), udp.remotePort());
    udp.write((const uint8_t*)"TL", 2);
    udp.write((uint8_t)0);
    udp.write((const uint8_t*)tlName, strlen(tlName));
    udp.endPacket();
  }
}

void tcpTick() {
  while (server.hasClient()) {
    WiFiClient nc = server.accept();
    nc.setNoDelay(true);
    int slot = -1;
    for (byte i = 0; i < TL_TCP_CLIENTS; i++) {
      if (!tcp[i].cl.connected()) {
        slot = i;
        break;
      }
    }
    if (slot < 0) {   // все заняты - вытесняем самого молчаливого
      uint32_t maxIdle = 0;
      for (byte i = 0; i < TL_TCP_CLIENTS; i++) {
        uint32_t idle = millis() - tcp[i].last;
        if (slot < 0 || idle > maxIdle) {
          maxIdle = idle;
          slot = i;
        }
      }
    }
    tcp[slot].cl.stop();
    tcp[slot].cl = nc;
    tcp[slot].state = 0;
    tcp[slot].last = millis();
  }

  for (byte i = 0; i < TL_TCP_CLIENTS; i++) {
    TcpSlot &s = tcp[i];
    if (!s.cl.connected()) continue;
    if (millis() - s.last > TL_TCP_TIMEOUT) {
      s.cl.stop();
      continue;
    }
    byte frames = 0;
    while (s.cl.available() && frames < 8) {
      byte b = s.cl.read();
      switch (s.state) {
        case 0: if (b == 'T') s.state = 1; break;
        case 1: s.state = (b == 'L') ? 2 : (b == 'T' ? 1 : 0); break;
        case 2:
          if (b == 0 || b > TL_MAX_PAYLOAD) s.state = (b == 'T') ? 1 : 0;
          else {
            s.need = b;
            s.len = 0;
            s.state = 3;
          }
          break;
        case 3:
          s.buf[s.len++] = b;
          if (s.len >= s.need) {
            s.state = 0;
            s.last = millis();
            frames++;
            replyCl = &s.cl;
            handleCmd(s.buf, s.len);
            replyCl = nullptr;
          }
          break;
      }
    }
  }
}
