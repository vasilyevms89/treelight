/*
  TreeLight - гирлянда на ёлку с картой светодиодов по камере телефона.
  Идея и часть кода - GyverTwink (AlexGyver, 2021), переписано заново.

  Плата: ESP8266 (NodeMCU / Wemos D1 mini), ядро ESP8266 3.x
  Библиотеки: FastLED (3.6+, для RGBW - 3.9+), EncButton 2.0, EEManager
  Связь с приложением: TCP, порт TL_PORT, поиск mDNS "_treelight._tcp"
  Протокол: docs/PROTOCOL.md

  Индикация при включении:
    мигает синим    - открыта точка настройки Wi-Fi (TreeLight-xxxxxx)
    мигает жёлтым   - подключаемся к роутеру
    мигнул зелёным  - подключились
    мигнул красным  - не удалось подключиться, работаем точкой доступа
    мигнул розовым  - работаем точкой доступа
  Обновление по воздуху (ota.ino): Arduino IDE (сетевой порт), браузер http://treelight-xxxxxx.local/update,
  приложение (Настройки -> Обновить прошивку). Пароль - TL_OTA_PASS.
  Кнопка: 1 клик - вкл/выкл, 2 клика - следующий эффект, удержание - яркость,
          удержание при включении - сброс Wi-Fi (точка настройки)
*/

// ================ НАСТРОЙКИ ================
#define BTN_PIN 0         // кнопка: GPIO0 (на NodeMCU и D1 mini подписан D3)
#define BTN_TOUCH 0       // 1 - сенсорная кнопка, 0 - обычная
#define LED_PIN 5         // лента: GPIO5 (на NodeMCU и D1 mini подписан D1)
                          // номера GPIO, а не D1/D3: у платы "WeMos D1 R1" в Arduino IDE D1 = GPIO1 (TX)
#define LED_MAX 500       // макс. светодиодов (RAM ~6 байт/шт, EEPROM 3 байта/шт)
#define LED_DEF_COUNT 300 // светодиодов по умолчанию

#define TL_PORT 8888      // TCP и UDP
#define TL_AP_PASS "12345678"   // пароль точки доступа (пусто "" - открытая)
#define TL_OTA_PASS "treelight" // пароль обновления по воздуху (Arduino IDE, браузер, приложение) - смените!
#define TL_TCP_CLIENTS 3  // телефонов одновременно
#define TL_VERSION_MAJOR 1
#define TL_VERSION_MINOR 12
//#define TL_DEBUG        // отладка в Serial 115200

// ================== LIBS ==================
#include <ESP8266WiFi.h>
#include <WiFiUdp.h>
#include <ESP8266mDNS.h>
#include <ESP8266WebServer.h>
#include <DNSServer.h>
#include <ArduinoOTA.h>
#define FASTLED_ESP8266_RAW_PIN_ORDER   // LED_PIN - номер GPIO при любой выбранной плате
#include <FastLED.h>
#include <EEManager.h>
#include <EncButton.h>
#include "palettes.h"
#include "Timer.h"
#include "protocol.h"
#include "font.h"

#ifdef TL_DEBUG
#define DEBUGLN(x) Serial.println(x)
#define DEBUG(x) Serial.print(x)
// шаг запуска: печатаем и ждём, пока уйдёт в порт (если дальше зависнет - будет видно где)
#define STEP(x) do { Serial.print(F("[шаг] ")); Serial.print(F(x)); Serial.print(F("  heap=")); Serial.println(ESP.getFreeHeap()); Serial.flush(); } while (0)
#else
#define DEBUGLN(x)
#define DEBUG(x)
#define STEP(x)
#endif

// ================== ЭФФЕКТЫ / ЧИПЫ ==================
#define EFF_TYPES 7                              // effects.ino
#define EFF_TOTAL (EFF_TYPES * PALETTE_COUNT)    // 84
#define TEXT_SLOTS 8                             // бегущая строка: текстов (text.ino)
#define TEXT_LEN 48                              // символов в тексте
#define PROG_TOTAL (EFF_TOTAL + TEXT_SLOTS)      // номера 84..91 - тексты
#define CHIP_COUNT (FASTLED_VERSION >= 3009000 ? 13 : 12)   // strip.ino
#define ORDER_COUNT 6

// режимы карты
#define MAP_NONE 0   // не калибровано - эффекты по номеру светодиода
#define MAP_FLAT 1   // 1 ракурс (окно, стена)
#define MAP_WALL 2   // 3 ракурса, ёлка у стены (3D передней половины)
#define MAP_ROOM 3   // 4 ракурса, ёлка в центре комнаты (полное 3D)

// ================== EEPROM ==================
struct WifiCfg {
  char ssid[33] = "";
  char pass[65] = "";
  bool apMode = false;    // true - работать точкой доступа без роутера
};
WifiCfg wifiCfg;
EEManager EEwifi(wifiCfg);

struct Cfg {
  uint16_t ledCount = LED_DEF_COUNT;
  bool power = 1;
  byte bright = 120;
  bool autoCh = 1;
  bool rndCh = 0;
  byte prdCh = 2;         // минут
  bool offOn = 0;         // таймер выключения включён
  byte offMin = 60;
  byte chip = 0;          // strip.ino
  byte order = 0;         // RGB
  byte curEff = 0;
};
Cfg cfg;
EEManager EEcfg(cfg);

struct Effect {
  bool fav = false;       // звёздочки ставит пользователь
  byte scale = 128;
  byte speed = 128 + 8;   // 128 + уровень (-20..+20), 0 - стоит
};
Effect effs[EFF_TOTAL];
EEManager EEeff(effs);

struct MapData {
  byte mode = MAP_NONE;
  byte xyz[LED_MAX][3];   // x слева направо, y снизу вверх, z к зрителю; ось ёлки x=z=128
};
MapData map3d;
EEManager EEmap(map3d);

// дополнение к карте (отдельный блок в конце EEPROM - старая карта не сбрасывается)
struct MapExtra {
  byte aspect = 85;       // полуширина основания ёлки / высота * 255 (85 = 1/3) - для спирали под 45°
};
MapExtra mapx;
EEManager EEmapx(mapx);

// бегущая строка (text.ino): символ - номер в шрифте font.h
struct TextItem {
  bool fav = false;
  byte speed = 128 + 3;            // 128 + уровень -8..+8
  byte bg[3] = {8, 49, 66};        // фон
  byte fg[3] = {255, 255, 255};    // буквы
  byte size = 0;                   // не используется (в 1.5 - размер)
  byte len = 0;
  byte g[TEXT_LEN];
};
TextItem texts[TEXT_SLOTS];
EEManager EEtext(texts);
byte textRows = 12;               // квадратов по высоте ёлки для бегущей строки (text.ino)

// метка в файле прошивки: по ней приложение проверяет .bin перед обновлением
#define TL_STR2(x) #x
#define TL_STR(x) TL_STR2(x)
const char tlMarker[] PROGMEM = "TLFW:" TL_STR(TL_VERSION_MAJOR) "." TL_STR(TL_VERSION_MINOR) ":" TL_STR(TL_PROTO) ":TreeLight";

// ================== ОБЪЕКТЫ ==================
CRGB leds[LED_MAX];        // кадр эффекта
CRGB outLeds[LED_MAX];     // то, что реально уходит в ленту (с учётом порядка цветов), strip.ino
uint16_t stripCount = LED_MAX;
CLEDController *strip;
ESP8266WebServer *web = nullptr;   // страницы настройки и обновления (wifi.ino, ota.ino)
EncButton<EB_TICK, BTN_PIN> btn;
WiFiServer server(TL_PORT);
WiFiUDP udp;
IPAddress myIP;
char tlName[20];          // treelight-xxxxxx

// ================== СОСТОЯНИЕ ==================
Timer switchTmr(60000ul, false);
Timer offTmr(60000ul, false);
Timer forceTmr(60000ul, false);   // показ выбранного в приложении эффекта
byte forceEff = 0;
bool calibF = false;      // идёт калибровка: эффекты выключены, лентой управляет приложение
uint32_t calibLast = 0;   // последняя команда во время калибровки
byte calibBright = 120;
uint32_t testTmr = 0;     // тест цветов / тест направления
byte testKind = 0;        // 0 - RGB, 1..4 - бегущая плоскость (strip.ino)
uint32_t rebootTmr = 0;
bool otaActive = false;   // идёт обновление прошивки - эффекты стоп
byte ledAngle[LED_MAX];   // угол вокруг ствола (0..255), считается из карты
byte ledRadius[LED_MAX];  // расстояние от ствола (0..127), считается из карты
bool mapDirty = false;    // карта в RAM изменена, но не сохранена

// ================== SETUP ==================
void setup() {
#ifdef TL_DEBUG
  Serial.begin(115200);
  delay(100);
  Serial.println();
  Serial.printf("TreeLight %d.%d, FastLED %d, chip %06x\n", TL_VERSION_MAJOR, TL_VERSION_MINOR, FASTLED_VERSION, ESP.getChipId());
  Serial.print(F("Причина перезагрузки: "));
  Serial.println(ESP.getResetInfo());
  Serial.printf("Флеш: %u КБ, под прошивку свободно %u КБ\n", ESP.getFlashChipRealSize() / 1024, ESP.getFreeSketchSpace() / 1024);
#endif
  sprintf(tlName, "treelight-%06x", ESP.getChipId());
  if (BTN_TOUCH) btn.setButtonLevel(HIGH);
  STEP("палитры");
  initPalettes();

  STEP("EEPROM");
  EEPROM.begin(4096);
  bool wifiFirst = EEwifi.begin(0, 'T');
  EEcfg.begin(EEwifi.nextAddr(), 'T');
  EEeff.begin(EEcfg.nextAddr(), 'R');   // 'R' - новые шкалы масштаба/скорости, без звёздочек (сброс один раз)
  EEmap.begin(EEeff.nextAddr(), (uint8_t)(LED_MAX & 0xFF) ^ 'M');
  EEmapx.begin(EEmap.nextAddr(), 'X');
  if (mapx.aspect < 10) mapx.aspect = 85;
  if (EEtext.begin(EEmapx.nextAddr(), 'S')) {   // первый запуск: пример текста
    textFromUtf8(0, "С Новым годом!");
    EEtext.updateNow();
  }
  cfg.ledCount = constrain(cfg.ledCount, 1, LED_MAX);
  if (cfg.curEff >= PROG_TOTAL) cfg.curEff = 0;
#ifdef TL_DEBUG
  Serial.printf("  wifi: %s, ssid='%s', ap=%d; светодиодов %u, чип %u, порядок %u, карта %u\n",
                wifiFirst ? "первый запуск" : "из памяти", wifiCfg.ssid, wifiCfg.apMode, cfg.ledCount, cfg.chip, cfg.order, map3d.mode);
#endif
  STEP("геометрия");
  updateGeometry();

  STEP("лента");
  startStrip();                       // strip.ino
  STEP("лента запущена (первые 3 должны гореть R G B)");
  if (wifiFirst || checkButton()) {
    STEP("портал настройки Wi-Fi");
    setupPortal();                    // wifi.ino, до перезагрузки не выходит
  }
  STEP("Wi-Fi");
  startWiFi();                        // wifi.ino
  STEP("сеть");
  startNetwork();                     // network.ino
  STEP("готово");

  switchTmr.setPrd(cfg.prdCh * 60000ul);
  if (cfg.autoCh) switchTmr.restart();
  offTmr.setPrd(cfg.offMin * 60000ul);
  cfg.offOn = false;                  // таймер выключения не переживает перезагрузку
  stripSetCount(cfg.ledCount);
}

// ================== LOOP ==================
void loop() {
  button();
  EEcfg.tick();
  EEeff.tick();
  EEtext.tick();
  MDNS.update();
  networkTick();                      // network.ino

  if (forceTmr.ready()) forceTmr.stop();
  if (!forceTmr.state() && switchTmr.ready()) switchEff(false);

  if (offTmr.ready()) {
    offTmr.stop();
    cfg.offOn = false;
    cfg.power = false;
    stripShow(0);
    EEcfg.update();
    notifyState(nullptr);
  }

  if (rebootTmr && millis() - rebootTmr > 500) {
    EEcfg.updateNow();
    EEeff.updateNow();
    EEtext.updateNow();
    tcpCloseAll();
    delay(50);
    ESP.restart();
  }

  // приложение пропало посреди калибровки - через 2 минуты возвращаемся к эффектам
  if (calibF && millis() - calibLast > 120000ul) {
    calibF = false;
    EEmap.begin(EEeff.nextAddr(), (uint8_t)(LED_MAX & 0xFF) ^ 'M');
    updateGeometry();
  }

  if (otaActive) return;   // идёт обновление - лента показывает прогресс

  if (testTmr) {
    if (millis() - testTmr > 4000) testTmr = 0;
    else stripTestTick();             // strip.ino
    return;
  }
  if (!calibF && cfg.power) effects();
}
