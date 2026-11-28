// ================== КОМАНДЫ ПРИЛОЖЕНИЯ ==================
// d[0] - команда, n - длина. Коды и форматы - protocol.h / docs/PROTOCOL.md

byte parityBits(uint16_t x) {
  byte p = 0;
  while (x) {
    p ^= x & 1;
    x >>= 1;
  }
  return p;
}

// код светодиода для калибровки: номер + 2 контрольных бита (как в приложении)
uint16_t ledCode(uint16_t i, byte nbits) {
  return i | (parityBits(i) << nbits) | (parityBits(i & 0x5555) << (nbits + 1));
}

void sendState() {
  byte a[16];
  byte n = fillState(a);
  reply(a, n);
}

void sendEff(byte k) {
  byte a[5] = {CMD_EFF_GET, k, effs[k].fav, effs[k].scale, effs[k].speed};
  reply(a, 5);
}

void sendText(byte k) {
  TextItem& t = texts[k];
  byte a[12 + TEXT_LEN] = {CMD_TEXT_GET, k, t.fav, t.speed, t.bg[0], t.bg[1], t.bg[2], t.fg[0], t.fg[1], t.fg[2], textRows, t.len};
  memcpy(a + 12, t.g, t.len);
  reply(a, 12 + t.len);
}

void applySet(byte key, uint16_t v) {
  switch (key) {
    case KEY_POWER:
      cfg.power = v;
      if (!cfg.power) stripShow(0);
      break;
    case KEY_BRIGHT: cfg.bright = v; break;
    case KEY_LED_COUNT:
      cfg.ledCount = constrain(v, 1, LED_MAX);
      stripClear();
      stripShow(0);
      stripSetCount(cfg.ledCount);
      updateGeometry();
      break;
    case KEY_AUTO:
      cfg.autoCh = v;
      if (cfg.autoCh) switchTmr.restart();
      else switchTmr.stop();
      break;
    case KEY_RANDOM: cfg.rndCh = v; break;
    case KEY_PERIOD:
      cfg.prdCh = constrain(v, 1, 60);
      switchTmr.setPrd(cfg.prdCh * 60000ul);
      if (cfg.autoCh) switchTmr.restart();
      break;
    case KEY_OFF_ON:
      cfg.offOn = v;
      if (cfg.offOn) offTmr.restart();
      else offTmr.stop();
      break;
    case KEY_OFF_MIN:
      cfg.offMin = constrain(v, 1, 240);
      offTmr.setPrd(cfg.offMin * 60000ul);
      if (cfg.offOn) offTmr.restart();
      break;
    case KEY_CHIP:
      if (v < CHIP_COUNT && v != cfg.chip) {
        cfg.chip = v;
        EEcfg.updateNow();
        rebootTmr = millis();
      }
      break;
    case KEY_ORDER:
      if (v < ORDER_COUNT) {
        cfg.order = v;
        stripTest(0);
      }
      break;
    case KEY_EFFECT:
      if (v < PROG_TOTAL) {
        cfg.curEff = v;
        forceTmr.stop();
        if (cfg.autoCh) switchTmr.restart();
      }
      break;
  }
  EEcfg.update();
}

void handleCmd(byte* d, int n) {
  if (n < 1) return;
  if (calibF) calibLast = millis();

  switch (d[0]) {
    case CMD_INFO: {
        byte a[40];
        a[0] = CMD_INFO;
        a[1] = TL_PROTO;
        a[2] = TL_VERSION_MAJOR;
        a[3] = TL_VERSION_MINOR;
        a[4] = LED_MAX & 0xFF;
        a[5] = LED_MAX >> 8;
        a[6] = CHIP_COUNT;
        a[7] = EFF_TYPES;
        a[8] = PALETTE_COUNT;
        a[9] = (WiFi.getMode() & WIFI_AP) ? 1 : 0;
        byte len = strlen(tlName);
        memcpy(a + 10, tlName, len);
        reply(a, 10 + len);
      }
      break;

    case CMD_STATE:
      sendState();
      break;

    case CMD_SET:
      if (n < 3) return;
      applySet(d[1], d[2] | (n > 3 ? d[3] << 8 : 0));
      sendState();
      notifyState(replyCl);
      break;

    case CMD_NEXT:
      forceTmr.stop();
      switchEff(true);      // разошлёт состояние всем
      if (cfg.autoCh) switchTmr.restart();
      break;

    case CMD_PING: {
        byte a[1] = {CMD_PING};
        reply(a, 1);
      }
      break;

    case CMD_WIFI_SET: {
        // [06, ssidLen, ssid..., passLen, pass..., apMode]
        if (n < 4) return;
        byte sl = d[1];
        if (sl > 32 || 2 + sl >= n) return;
        byte pl = d[2 + sl];
        if (pl > 64 || 3 + sl + pl >= n) return;
        String ssid, pass;
        for (byte i = 0; i < sl; i++) ssid += (char)d[2 + i];
        for (byte i = 0; i < pl; i++) pass += (char)d[3 + sl + i];
        saveWifi(ssid, pass, d[3 + sl + pl]);
        byte a[2] = {CMD_WIFI_SET, 1};
        reply(a, 2);
        rebootTmr = millis();
      }
      break;

    case CMD_DIAG: {
        // причина последней перезагрузки: 0 питание, 1 аппаратный watchdog, 2 исключение,
        // 3 программный watchdog, 4 программная перезагрузка, 5 deep sleep, 6 кнопка RESET
        rst_info* ri = ESP.getResetInfoPtr();
        String why = ESP.getResetReason();
        byte a[64];
        a[0] = CMD_DIAG;
        a[1] = ri->reason;
        a[2] = ri->exccause;
        uint32_t up = millis() / 1000;
        memcpy(a + 3, &up, 4);
        uint16_t heap = ESP.getFreeHeap(), blk = ESP.getMaxFreeBlockSize();
        memcpy(a + 7, &heap, 2);
        memcpy(a + 9, &blk, 2);
        byte len = min((int)why.length(), 50);
        memcpy(a + 11, why.c_str(), len);
        reply(a, 11 + len);
      }
      break;

    case CMD_REBOOT: {
        byte a[1] = {CMD_REBOOT};
        reply(a, 1);
        rebootTmr = millis();
      }
      break;

    // ---------- эффекты ----------
    case CMD_EFF_GET:
      if (n < 2 || d[1] >= EFF_TOTAL) return;
      sendEff(d[1]);
      break;

    case CMD_EFF_SET:
      if (n < 5 || d[1] >= EFF_TOTAL) return;
      effs[d[1]].fav = d[2];
      effs[d[1]].scale = d[3];
      effs[d[1]].speed = d[4];
      EEeff.update();
    // fall through - и показываем его
    case CMD_EFF_PREVIEW:
      if (n < 2 || d[1] >= PROG_TOTAL) return;
      forceEff = d[1];
      forceTmr.restart();
      if (d[1] < EFF_TOTAL) sendEff(d[1]);
      else sendText(d[1] - EFF_TOTAL);
      notifyState(nullptr);
      break;

    case CMD_TEXT_GET:
      if (n < 2 || d[1] >= TEXT_SLOTS) return;
      sendText(d[1]);
      break;

    case CMD_TEXT_SET: {
        if (n < 12 || d[1] >= TEXT_SLOTS) return;
        byte len = min((int)d[11], TEXT_LEN);
        if (n < 12 + len) return;
        TextItem& t = texts[d[1]];
        t.fav = d[2];
        t.speed = d[3];
        memcpy(t.bg, d + 4, 3);
        memcpy(t.fg, d + 7, 3);
        t.len = 0;
        for (byte k = 0; k < len; k++) {
          if (d[12 + k] < FONT_GLYPHS) t.g[t.len++] = d[12 + k];
        }
        textChanged(d[1]);
        EEtext.update();
        forceEff = EFF_TOTAL + d[1];
        forceTmr.restart();
        sendText(d[1]);
        notifyState(nullptr);
      }
      break;

    case CMD_EFF_FAVS: {
        byte a[2 + (EFF_TOTAL + 7) / 8];
        memset(a, 0, sizeof(a));
        a[0] = CMD_EFF_FAVS;
        a[1] = EFF_TOTAL;
        for (byte i = 0; i < EFF_TOTAL; i++) {
          if (effs[i].fav) a[2 + i / 8] |= 1 << (i % 8);
        }
        reply(a, sizeof(a));
      }
      break;

    // ---------- калибровка ----------
    case CMD_CAL_BEGIN:
      calibF = true;
      calibLast = millis();
      calibBright = (n > 1 && d[1]) ? d[1] : 120;
      testTmr = 0;
      stripClear();
      stripShow(0);
      reply(d, 1);
      notifyState(replyCl);
      break;

    case CMD_CAL_SHOW: {
        // [21, seq, mode, a, b, c]
        if (n < 3) return;
        byte mode = d[2];
        stripClear();
        if (mode == 1) {
          for (uint16_t i = 0; i < cfg.ledCount; i++) leds[i] = CRGB::White;
        } else if (mode == 2 && n >= 6) {
          byte bit = d[3], inv = d[4], nb = d[5];
          for (uint16_t i = 0; i < cfg.ledCount; i++) {
            bool on = ((ledCode(i, nb) >> bit) & 1) != (inv != 0);
            if (on) leds[i] = CRGB::White;
          }
        } else if (mode == 3 && n >= 5) {
          uint16_t k = d[3] | (d[4] << 8);
          if (k < cfg.ledCount) leds[k] = CRGB::White;
        }
        stripShow(calibBright);   // вывод завершён - теперь подтверждаем
        byte a[2] = {CMD_CAL_SHOW, d[1]};
        reply(a, 2);
      }
      break;

    case CMD_CAL_END:
      calibF = false;
      stripClear();
      reply(d, 1);
      notifyState(replyCl);
      break;

    case CMD_MAP_PUT: {
        // [23, mode, start lo, hi, count, x,y,z ...]
        if (n < 5) return;
        uint16_t start = d[2] | (d[3] << 8);
        byte cnt = d[4];
        if (n < 5 + cnt * 3) return;
        if (d[1] <= MAP_ROOM) map3d.mode = d[1];
        for (byte k = 0; k < cnt; k++) {
          uint16_t i = start + k;
          if (i >= LED_MAX) break;
          map3d.xyz[i][0] = d[5 + k * 3];
          map3d.xyz[i][1] = d[6 + k * 3];
          map3d.xyz[i][2] = d[7 + k * 3];
        }
        mapDirty = true;
        byte a[5] = {CMD_MAP_PUT, d[1], d[2], d[3], cnt};
        reply(a, 5);
      }
      break;

    case CMD_MAP_SAVE:
      if (n > 1 && d[1] <= MAP_ROOM) map3d.mode = d[1];
      if (n > 2 && d[2] >= 10) {
        mapx.aspect = d[2];
        EEmapx.updateNow();
      }
      updateGeometry();
      EEmap.updateNow();
      mapDirty = false;
      {
        byte a[2] = {CMD_MAP_SAVE, map3d.mode};
        reply(a, 2);
      }
      notifyState(replyCl);
      break;

    case CMD_MAP_GET: {
        // [25, start lo, hi, count] -> [25, start lo, hi, count, xyz...]
        if (n < 4) return;
        uint16_t start = d[1] | (d[2] << 8);
        byte cnt = min((int)d[3], 40);
        byte a[5 + 40 * 3];
        a[0] = CMD_MAP_GET;
        a[1] = d[1];
        a[2] = d[2];
        byte k = 0;
        for (; k < cnt && start + k < LED_MAX; k++) {
          a[4 + k * 3] = map3d.xyz[start + k][0];
          a[5 + k * 3] = map3d.xyz[start + k][1];
          a[6 + k * 3] = map3d.xyz[start + k][2];
        }
        a[3] = k;
        reply(a, 4 + k * 3);
      }
      break;

    case CMD_MAP_RELOAD:
      EEmap.begin(EEeff.nextAddr(), (uint8_t)(LED_MAX & 0xFF) ^ 'M');
      updateGeometry();
      mapDirty = false;
      reply(d, 1);
      notifyState(replyCl);
      break;

    case CMD_TEST:
      if (n < 2) return;
      updateGeometry();
      stripTest(d[1]);
      {
        byte a[2] = {CMD_TEST, d[1]};
        reply(a, 2);
      }
      break;
  }
}
