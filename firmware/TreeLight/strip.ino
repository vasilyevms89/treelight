// ================== ЛЕНТА: тип чипа, порядок цветов, тесты ==================
/*
  Тип чипа в FastLED задаётся при компиляции, поэтому все чипы вкомпилированы,
  а при старте создаётся только выбранный. Смена чипа -> EEPROM -> перезагрузка.
  Порядок цветов - программно (контроллер всегда RGB). Меняется сразу.

  Номера чипов - часть протокола (приложение хранит такой же список).
  Новые - только в конец.
    0  WS2811 (800 кГц)            7  TM1803
    1  WS2812B/WS2812/WS2815/GS1903 8  TM1829
    2  WS2813                      9  UCS1903 (400 кГц)
    3  WS2811 (400 кГц)            10 UCS1903B
    4  SK6812 (RGB)                11 GW6205
    5  SK6822 / APA106             12 SK6812 RGBW (только FastLED 3.9+)
    6  TM1809 / TM1804 / TM1812
  Порядок: 0 RGB, 1 RBG, 2 GRB, 3 GBR, 4 BRG, 5 BGR
*/

static const uint8_t ORDERS[ORDER_COUNT][3] = {
  {0, 1, 2}, {0, 2, 1}, {1, 0, 2}, {1, 2, 0}, {2, 0, 1}, {2, 1, 0}
};


void startStrip() {
  if (cfg.chip >= CHIP_COUNT) cfg.chip = 0;
  if (cfg.order >= ORDER_COUNT) cfg.order = 0;
  switch (cfg.chip) {
    case 1:  strip = &FastLED.addLeds<WS2812B, LED_PIN, RGB>(outLeds, LED_MAX); break;
    case 2:  strip = &FastLED.addLeds<WS2813, LED_PIN, RGB>(outLeds, LED_MAX); break;
    case 3:  strip = &FastLED.addLeds<WS2811_400, LED_PIN, RGB>(outLeds, LED_MAX); break;
    case 4:  strip = &FastLED.addLeds<SK6812, LED_PIN, RGB>(outLeds, LED_MAX); break;
    case 5:  strip = &FastLED.addLeds<SK6822, LED_PIN, RGB>(outLeds, LED_MAX); break;
    case 6:  strip = &FastLED.addLeds<TM1809, LED_PIN, RGB>(outLeds, LED_MAX); break;
    case 7:  strip = &FastLED.addLeds<TM1803, LED_PIN, RGB>(outLeds, LED_MAX); break;
    case 8:  strip = &FastLED.addLeds<TM1829, LED_PIN, RGB>(outLeds, LED_MAX); break;
    case 9:  strip = &FastLED.addLeds<UCS1903, LED_PIN, RGB>(outLeds, LED_MAX); break;
    case 10: strip = &FastLED.addLeds<UCS1903B, LED_PIN, RGB>(outLeds, LED_MAX); break;
    case 11: strip = &FastLED.addLeds<GW6205, LED_PIN, RGB>(outLeds, LED_MAX); break;
#if FASTLED_VERSION >= 3009000
    case 12: {
        // белый канал вычисляется из цвета, порядок байт R-G-B-W
        // (перестановка R/G/B - обычной настройкой порядка цветов)
        static RGBWEmulatedController<WS2812Controller800Khz<LED_PIN, RGB>, RGB> rgbwCtrl(
          Rgbw(kRGBWDefaultColorTemp, kRGBWExactColors, W3));
        strip = &FastLED.addLeds(&rgbwCtrl, outLeds, LED_MAX);
      }
      break;
#endif
    default: strip = &FastLED.addLeds<WS2811, LED_PIN, RGB>(outLeds, LED_MAX); break;
  }
  strip->setCorrection(TypicalLEDStrip);
  stripSetCount(LED_MAX);
  stripClear();
  stripShow(0);
  stripSetCount(cfg.ledCount);
  // первые три - красный, зелёный, синий: сразу видно, верный ли порядок цветов
  leds[0] = CRGB::Red;
  leds[1] = CRGB::Green;
  leds[2] = CRGB::Blue;
  stripShow(60);
}

void stripSetCount(uint16_t n) {
  stripCount = constrain(n, 1, LED_MAX);
  strip->setLeds(outLeds, stripCount);
}

void stripClear() {
  memset((void*)leds, 0, sizeof(leds));
}

CRGB remapColor(const CRGB& c) {
  const uint8_t* m = ORDERS[cfg.order < ORDER_COUNT ? cfg.order : 0];
  CRGB o;
  o.raw[0] = c.raw[m[0]];
  o.raw[1] = c.raw[m[1]];
  o.raw[2] = c.raw[m[2]];
  return o;
}

// вывести leds[] на ленту
void stripShow(uint8_t bri) {
  for (uint16_t i = 0; i < stripCount; i++) outLeds[i] = remapColor(leds[i]);
  strip->showLeds(bri);
}

// залить всю ленту цветом, leds[] не трогаем
void stripShowColor(const CRGB& color, uint8_t bri) {
  CRGB c = remapColor(color);
  for (uint16_t i = 0; i < stripCount; i++) outLeds[i] = c;
  strip->showLeds(bri);
}

// ---------- тесты (4 с) ----------
// kind 0: красный-зелёный-синий по кругу (проверка порядка цветов)
// kind 1: плоскость слева направо, 2: снизу вверх, 3: сзади вперёд (к зрителю),
// kind 4: луч вокруг ствола по часовой стрелке (если смотреть сверху)
void stripTest(byte kind) {
  testKind = kind;
  testTmr = millis();
  if (!testTmr) testTmr = 1;
}

void stripTestTick() {
  static uint32_t tmr;
  if (millis() - tmr < 20) return;
  tmr = millis();
  uint32_t t = millis() - testTmr;
  if (testKind == 0) {
    for (uint16_t i = 0; i < stripCount; i++) {
      leds[i] = (i % 3 == 0) ? CRGB::Red : (i % 3 == 1 ? CRGB::Green : CRGB::Blue);
    }
    stripShow(80);
    return;
  }
  // бегущая плоскость: позиция 0..255 за 2 с, дважды
  int pos = (t % 2000) * 300 / 2000 - 22;
  for (uint16_t i = 0; i < stripCount; i++) {
    int v;
    switch (testKind) {
      case 1: v = map3d.xyz[i][0]; break;
      case 2: v = map3d.xyz[i][1]; break;
      case 3: v = map3d.xyz[i][2]; break;
      default: v = ledAngle[i]; break;
    }
    int d = abs(v - pos);
    if (testKind == 4) d = min(d, 256 - d);
    leds[i] = d < 22 ? CRGB(CRGB::White).nscale8(255 - d * 11) : CRGB(0, 0, 8);
  }
  stripShow(120);
}
