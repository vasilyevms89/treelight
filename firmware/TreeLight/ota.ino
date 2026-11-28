// ================== ОБНОВЛЕНИЕ ПРОШИВКИ ПО ВОЗДУХУ ==================
/*
  Три способа (все защищены паролем TL_OTA_PASS):
  1. Arduino IDE: Инструменты -> Порт -> сетевой порт "treelight-xxxxxx" -> Загрузить.
  2. Браузер: http://treelight-xxxxxx.local/update (или http://IP/update),
     логин admin, пароль TL_OTA_PASS. Файл .bin: Скетч -> Экспорт бинарного файла.
  3. Приложение TreeLight: Настройки -> Обновить прошивку (тот же /update).
  Настройки, Wi-Fi и карта ёлки сохраняются (они в EEPROM, отдельно от программы).
  Во время обновления эффекты остановлены, на ленте - полоска прогресса шагами по 10%.
*/

size_t otaTotal = 0;   // ожидаемый размер (если приложение его передало)
bool otaOk = false;

// Вывод на ленту во время приёма прошивки. Пока по Wi-Fi идёт поток данных, прерывания приходят
// постоянно и FastLED обрывает кадр (лента остаётся тёмной). Поэтому перед выводом - пауза:
// мы не забираем данные, буфер приёма заполняется, и компьютер/телефон сам перестаёт слать.
// Наступает тишина - кадр выводится целиком. Пауза 10 раз за обновление - +0,3 с.
void otaShow(uint8_t bri) {
  delay(30);
  stripShow(bri);
}

// полоска прогресса на ленте шагами по 10%: синим горит доля ленты, остальное погашено;
// лента держит кадр сама, так что полоска видна до следующего шага. В конце - зелёный/красный
byte otaStep = 255;
void otaProgress(byte pct) {
  byte step = pct / 10;
  if (step == otaStep) return;
  otaStep = step;
  uint16_t n = (uint32_t)stripCount * step / 10;
  for (uint16_t i = 0; i < stripCount; i++) leds[i] = i < n ? CRGB(0, 0, 255) : CRGB(0, 0, 0);
  otaShow(80);
}

void otaBegin() {
  otaActive = true;
  otaStep = 255;
  calibF = false;
  testTmr = 0;
  stripClear();
  otaShow(0);
}

void otaFinish(bool ok) {
  stripShowColor(ok ? CRGB::Green : CRGB::Red, 60);   // приём закончен - Wi-Fi уже не мешает
  delay(ok ? 300 : 1000);
  if (!ok) {
    otaActive = false;
    stripShow(0);
  }
}

// ---------- 1. Arduino IDE ----------
void startArduinoOTA() {
  ArduinoOTA.setHostname(tlName);
  ArduinoOTA.setPassword(TL_OTA_PASS);
  ArduinoOTA.onStart([]() {
    otaBegin();
    tcpCloseAll();
  });
  ArduinoOTA.onProgress([](unsigned int done, unsigned int total) {
    otaProgress(total ? (uint32_t)done * 100 / total : 0);
  });
  ArduinoOTA.onEnd([]() {
    otaFinish(true);
  });
  ArduinoOTA.onError([](ota_error_t) {
    otaFinish(false);
  });
  ArduinoOTA.begin(false);                 // mDNS запускаем сами (network.ino)
  MDNS.enableArduino(8266, true);          // чтобы IDE увидела сетевой порт
}

// ---------- 2 и 3. Страница /update ----------
static const char OTA_PAGE[] PROGMEM = R"(<!DOCTYPE html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>TreeLight - обновление</title>
<style>body{font-family:sans-serif;max-width:440px;margin:20px auto;padding:0 16px;background:#0b1a12;color:#e8f5e9}
input,button{width:100%;font-size:17px;padding:10px;margin:8px 0;box-sizing:border-box;border-radius:8px;border:1px solid #4caf50}
button{background:#2e7d32;color:#fff;border:0}p{color:#a5d6a7}progress{width:100%;height:20px}</style></head><body>
<h2>&#127876; Обновление прошивки</h2><p id='i'></p>
<p>Выберите файл прошивки <b>.bin</b> (Arduino IDE: Скетч &rarr; Экспорт бинарного файла).
Настройки, Wi-Fi и карта ёлки сохранятся.</p>
<input type='file' id='f' accept='.bin'><button onclick='go()'>Обновить</button>
<progress id='p' value='0' max='100' hidden></progress><p id='s'></p>
<script>
fetch('/info').then(r=>r.json()).then(j=>{document.getElementById('i').innerHTML=j.name+'<br>Сейчас: версия '+j.ver});
function go(){var f=document.getElementById('f').files[0];if(!f)return;
var d=new FormData();d.append('firmware',f,f.name);var x=new XMLHttpRequest();
var p=document.getElementById('p'),s=document.getElementById('s');p.hidden=false;
x.upload.onprogress=e=>{if(e.lengthComputable)p.value=e.loaded*100/e.total};
x.onload=()=>{s.innerHTML=x.status==200?'Готово! Гирлянда перезагружается...':'Ошибка: '+x.responseText};
x.onerror=()=>{s.innerHTML='Связь прервалась'};
x.open('POST','/update?size='+f.size);x.send(d);s.innerHTML='Загрузка...'}
</script></body></html>)";

bool otaAuth() {
  if (web->authenticate("admin", TL_OTA_PASS)) return true;
  web->requestAuthentication(BASIC_AUTH, "TreeLight", "Нужен пароль обновления");
  return false;
}

void handleOtaUpload() {
  HTTPUpload& up = web->upload();
  if (up.status == UPLOAD_FILE_START) {
    otaOk = false;
    if (!web->authenticate("admin", TL_OTA_PASS)) return;   // ответ 401 даст обработчик ниже
    otaTotal = web->arg("size").toInt();
    otaBegin();
    uint32_t space = (ESP.getFreeSketchSpace() - 0x1000) & 0xFFFFF000;
    if (otaTotal > space) otaTotal = 0;
    if (!Update.begin(otaTotal ? otaTotal : space)) {
      DEBUGLN(Update.getErrorString());
    }
  } else if (up.status == UPLOAD_FILE_WRITE) {
    if (Update.isRunning() && Update.write(up.buf, up.currentSize) != up.currentSize) {
      DEBUGLN(Update.getErrorString());
    }
    if (otaTotal) otaProgress((uint32_t)up.totalSize * 100 / otaTotal);
  } else if (up.status == UPLOAD_FILE_END) {
    if (!otaActive) return;                              // не прошли пароль - ничего не начинали
    if (Update.isRunning()) otaOk = Update.end(true);   // true - размер берётся по факту
    otaFinish(otaOk);
  } else if (up.status == UPLOAD_FILE_ABORTED) {
    if (!otaActive) return;
    if (Update.isRunning()) Update.end(false);
    otaFinish(false);
  }
  yield();
}

void handleOtaDone() {
  if (!otaAuth()) return;
  if (otaOk) {
    web->send(200, "text/plain", "OK");
    delay(200);
    ESP.restart();
  } else {
    web->send(500, "text/plain", Update.hasError() ? Update.getErrorString() : String("файл не принят"));
    Update.clearError();
  }
}

void handleInfo() {
  char s[160];
  char mark[40];
  strncpy_P(mark, tlMarker, sizeof(mark) - 1);
  mark[sizeof(mark) - 1] = 0;
  sprintf(s, "{\"name\":\"%s\",\"ver\":\"%d.%d\",\"free\":%u,\"fw\":\"%s\"}", tlName, TL_VERSION_MAJOR, TL_VERSION_MINOR,
          (unsigned)((ESP.getFreeSketchSpace() - 0x1000) & 0xFFFFF000), mark);
  web->send(200, "application/json", s);
}

void handleHome() {
  String s = F("<!DOCTYPE html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>"
               "<title>TreeLight</title></head><body style='font-family:sans-serif;background:#0b1a12;color:#e8f5e9;max-width:440px;margin:20px auto;padding:0 16px'>"
               "<h2>&#127876; ");
  s += tlName;
  s += F("</h2><p>Управление - в приложении TreeLight.</p><p><a style='color:#81c784' href='/update'>Обновить прошивку</a></p></body></html>");
  web->send(200, "text/html", s);
}

// маршруты обновления - и в обычном режиме, и на странице первой настройки
void addOtaRoutes(ESP8266WebServer* w) {
  w->on("/update", HTTP_GET, []() {
    if (otaAuth()) web->send_P(200, "text/html", OTA_PAGE);
  });
  w->on("/update", HTTP_POST, handleOtaDone, handleOtaUpload);
  w->on("/info", HTTP_GET, handleInfo);
}

// веб-сервер в обычном режиме (в режиме первой настройки его создаёт wifi.ino)
void startWeb() {
  if (web) return;
  web = new ESP8266WebServer(80);
  web->on("/", handleHome);
  addOtaRoutes(web);
  web->begin();
  MDNS.addService("http", "tcp", 80);
}
