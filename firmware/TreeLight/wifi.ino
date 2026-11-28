// ================== Wi-Fi: портал настройки, роутер, точка доступа ==================
/*
  Первый запуск или удержание кнопки при включении -> точка "TreeLight-xxxxxx"
  (пароль TL_AP_PASS) со страницей настройки на 192.168.4.1. Телефон обычно сам
  открывает её; если нет - открыть браузер, адрес 192.168.4.1.
  Настроить Wi-Fi можно и из приложения (команда WIFI_SET), подключившись к этой точке.
*/

DNSServer *dns = nullptr;

bool checkButton() {
  uint32_t tmr = millis();
  while (millis() - tmr < 1500) {
    btn.tick();
    if (btn.state()) return true;
    yield();
  }
  return false;
}

void startAP() {
  char ssid[24];
  sprintf(ssid, "TreeLight-%06x", ESP.getChipId());
  WiFi.mode(WIFI_AP);
  WiFi.softAP(ssid, strlen(TL_AP_PASS) >= 8 ? TL_AP_PASS : nullptr);
  myIP = WiFi.softAPIP();
}

static const char PAGE_HEAD[] PROGMEM = R"(<!DOCTYPE html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>TreeLight</title>
<style>body{font-family:sans-serif;max-width:420px;margin:20px auto;padding:0 16px;background:#0b1a12;color:#e8f5e9}
input,select,button{width:100%;font-size:17px;padding:10px;margin:6px 0 14px;box-sizing:border-box;border-radius:8px;border:1px solid #4caf50}
button{background:#2e7d32;color:#fff;border:0}.s{background:#37474f}p{color:#a5d6a7}</style></head><body>
<h2>&#127876; TreeLight</h2>)";

void handleRoot() {
  String s = FPSTR(PAGE_HEAD);
  s += F("<p>Выберите домашнюю сеть Wi-Fi - гирлянда будет подключаться к ней.</p><form action='/save' method='post'>"
         "<label>Сеть</label><select name='ssid'>");
  int n = WiFi.scanNetworks();
  for (int i = 0; i < n && i < 20; i++) {
    String name = WiFi.SSID(i);
    name.replace("'", "&#39;");
    s += "<option value='" + name + "'>" + name + " (" + String(WiFi.RSSI(i)) + " dBm)</option>";
  }
  s += F("</select><label>или имя сети вручную</label><input name='ssid2' placeholder='если нет в списке'>"
         "<label>Пароль</label><input name='pass' type='password'>"
         "<button type='submit'>Подключить</button></form>"
         "<form action='/ap' method='post'><button class='s' type='submit'>Работать без роутера</button></form>"
         "<p>Без роутера телефон подключается к сети гирлянды напрямую.</p></body></html>");
  web->send(200, "text/html", s);
}

void saveWifi(const String& ssid, const String& pass, bool ap) {
  wifiCfg = WifiCfg();
  strncpy(wifiCfg.ssid, ssid.c_str(), 32);
  strncpy(wifiCfg.pass, pass.c_str(), 64);
  wifiCfg.apMode = ap;
  EEwifi.updateNow();
}

void handleSave() {
  String ssid = web->arg("ssid2");
  if (!ssid.length()) ssid = web->arg("ssid");
  saveWifi(ssid, web->arg("pass"), false);
  String s = FPSTR(PAGE_HEAD);
  s += F("<p>Сохранено. Гирлянда перезагрузится и подключится к сети. "
         "Подключите телефон к той же сети и откройте приложение TreeLight.</p></body></html>");
  web->send(200, "text/html", s);
  delay(1500);
  ESP.restart();
}

void handleAP() {
  saveWifi("", "", true);
  String s = FPSTR(PAGE_HEAD);
  s += F("<p>Гирлянда будет работать своей точкой доступа. Оставайтесь подключены к этой сети "
         "и откройте приложение TreeLight.</p></body></html>");
  web->send(200, "text/html", s);
  delay(1500);
  ESP.restart();
}

// блокирующий портал: выходит только перезагрузкой
void setupPortal() {
  DEBUGLN("Portal");
  startAP();
  WiFi.mode(WIFI_AP_STA);    // для сканирования сетей
  dns = new DNSServer();
  dns->start(53, "*", myIP);
  web = new ESP8266WebServer(80);
  web->on("/", handleRoot);
  web->on("/save", HTTP_POST, handleSave);
  web->on("/ap", HTTP_POST, handleAP);
  addOtaRoutes(web);                 // обновление прошивки работает и здесь
  web->onNotFound(handleRoot);       // captive portal: любой адрес -> страница настройки
  web->begin();
  // заодно работает TCP: приложение может прислать WIFI_SET
  startNetwork();
  while (true) {
    dns->processNextRequest();
    networkTick();                   // TCP, OTA и веб-страницы
    if (!otaActive) fader(CRGB::Blue);
    if (rebootTmr && millis() - rebootTmr > 500) ESP.restart();
    yield();
  }
}

void startWiFi() {
  if (wifiCfg.apMode || !wifiCfg.ssid[0]) {
    startAP();
    fadeBlink(CRGB::Magenta);
    return;
  }
  WiFi.mode(WIFI_STA);
  WiFi.hostname(tlName);
  WiFi.setSleepMode(WIFI_NONE_SLEEP);   // ответ за миллисекунды, а не 100-300 мс
  WiFi.setAutoReconnect(true);
  WiFi.begin(wifiCfg.ssid, wifiCfg.pass);
  uint32_t tmr = millis();
  while (millis() - tmr < 20000) {
    if (WiFi.status() == WL_CONNECTED) {
      myIP = WiFi.localIP();
      fadeBlink(CRGB::Green);
      DEBUG("IP: ");
      DEBUGLN(myIP);
      return;
    }
    fader(CRGB::Yellow);
    yield();
  }
  // роутер недоступен - работаем точкой, чтобы гирлянда управлялась
  fadeBlink(CRGB::Red);
  startAP();
}

// ---------- индикация ----------
void fader(CRGB color) {
  static uint32_t tmr;
  static int val = 0;
  static bool dir = true;
  if (millis() - tmr >= 20) {
    tmr = millis();
    val += dir ? 3 : -3;
    val = constrain(val, 5, 120);
    if (val >= 120 || val <= 5) dir = !dir;
    stripShowColor(color, val);
  }
}

void fadeBlink(CRGB color) {
  for (int i = 0; i < 200; i += 20) {
    stripShowColor(color, i);
    delay(20);
  }
  for (int i = 200; i > 0; i -= 20) {
    stripShowColor(color, i);
    delay(20);
  }
  stripShow(0);
}
