// ================== БЕГУЩАЯ СТРОКА ==================
/*
  Текст - строка символов шрифта font.h (рисованный, жирный: вертикальные штрихи в 2 точки;
  8 строк: прописные 7, строчные 5, хвосты 1).
  Раскладка (1.10): ёлка по высоте делится на TEXT_ROWS_ALL = 12 одинаковых квадратов, снизу вверх:
  0-1 - фон (отступ), 2-9 - строки шрифта 7..0, 10-11 - фон.
  По кругу квадраты той же ширины, что высоты (на середине текста, по пропорциям ёлки mapx.aspect):
  столбец - угол вокруг ствола (шов сзади), в плоском режиме - x слева направо.
  Квадрат крупнее шага ламп, в него попадает 1-2 лампы. Лампа горит цветом букв, если её
  квадрат - точка буквы, иначе - цветом фона. Без полутонов.
*/

#define TEXT_COLS 640      // столбцов текста в кэше (48 символов по ~12)
#define TEXT_GAP 8         // пустых столбцов между повторами строки

#define TEXT_BOTTOM_ROWS 2  // квадратов фона снизу (отступ)
#define TEXT_ROWS_ALL 12    // квадратов на высоту ёлки

byte textCache[TEXT_COLS][FONT_COLBYTES];   // столбцы текущего текста: по 4 бита на строку
uint16_t textW = 0;             // ширина текста, столбцов
int8_t textCached = -1;         // какой текст в кэше

// раскладка фиксированная - по карте ничего не меряем (вызов оставлен в updateGeometry)
void textMeasure() {
  textRows = TEXT_ROWS_ALL;
}

void textChanged(byte n) {
  if (textCached == n) textCached = -1;
}

// символ UTF-8 -> номер в шрифте (255 - нет такого)
byte glyphOf(uint16_t cp) {
  if (cp >= 32 && cp < 127) return cp - 32;
  if (cp >= 0x410 && cp < 0x450) return 95 + (cp - 0x410);
  static const uint16_t extra[] = {0x401, 0x451, 0x2116, 0xAB, 0xBB, 0x2014, 0x2013, 0x2026, 0xB0};   // Ёё№«»—–…°
  for (byte k = 0; k < sizeof(extra) / sizeof(extra[0]); k++) {
    if (extra[k] == cp) return 159 + k;
  }
  return 255;
}

void textFromUtf8(byte n, const char* s) {
  TextItem& t = texts[n];
  t.len = 0;
  const byte* p = (const byte*)s;
  while (*p && t.len < TEXT_LEN) {
    uint16_t cp = *p++;
    if (cp >= 0xE0 && p[0] && p[1]) {
      cp = ((cp & 0x0F) << 12) | ((p[0] & 0x3F) << 6) | (p[1] & 0x3F);
      p += 2;
    } else if (cp >= 0xC0 && p[0]) {
      cp = ((cp & 0x1F) << 6) | (p[0] & 0x3F);
      p++;
    }
    byte g = glyphOf(cp);
    if (g < FONT_GLYPHS) t.g[t.len++] = g;
  }
  textChanged(n);
}

// собрать столбцы текста n в кэш
void textBuild(byte n) {
  TextItem& t = texts[n];
  memset(textCache, 0, sizeof(textCache));
  int x = 0;
  for (byte k = 0; k < t.len; k++) {
    const uint8_t* gp = fontGlyphs + t.g[k] * 5;
    uint16_t start = pgm_read_byte(gp) | (pgm_read_byte(gp + 1) << 8);
    byte w = pgm_read_byte(gp + 2);
    int8_t off = (int8_t)pgm_read_byte(gp + 3);
    byte adv = pgm_read_byte(gp + 4);
    for (byte c = 0; c < w; c++) {
      int col = x + off + c;
      if (col < 0 || col >= TEXT_COLS) continue;
      const uint8_t* src = fontData + (uint32_t)(start + c) * FONT_COLBYTES;
      for (byte b = 0; b < FONT_COLBYTES; b++) {   // буквы могут слегка налезать друг на друга - берём ярче
        byte v = pgm_read_byte(src + b), o = textCache[col][b];
        textCache[col][b] = (max(v >> 4, o >> 4) << 4) | max(v & 15, o & 15);
      }
    }
    x += adv;
  }
  textW = constrain(x, 1, TEXT_COLS);
  textCached = n;
}

// яркость шрифта 0..15 в столбце col (0..textW+GAP), строке row (0..FONT_ROWS-1)
static inline byte textPix(int col, int row) {
  if (row < 0 || row >= FONT_ROWS || col < 0 || col >= (int)textW) return 0;
  byte v = textCache[col][row >> 1];
  return (row & 1) ? (v & 15) : (v >> 4);
}

void textFrame(byte n, byte fade) {
  static uint32_t pos = 0;   // сдвиг строки, 1/256 столбца
  TextItem& t = texts[n];
  if (textCached != n) textBuild(n);
  // скорость: уровень -8..+8, 1 - ~0,6 столбца в секунду, 8 - ~12; плюс - строка едет влево
  int level = constrain((int)t.speed - 128, -8, 8);
  uint32_t period = (uint32_t)(textW + TEXT_GAP) << 8;
  pos = (pos + period + level * (abs(level) + 4)) % period;
  // квадратов на оборот (x256): окружность на середине текста / высоту квадрата
  float asp = mapx.aspect / 255.0f;   // R / H
  float mid = (TEXT_BOTTOM_ROWS + FONT_ROWS / 2.0f) / TEXT_ROWS_ALL;   // высота середины текста, доля
  int32_t colsTurn = TWO_PI * asp * (1 - mid) * TEXT_ROWS_ALL * 256;   // H = 3R -> ~13
  int32_t colsFlat = 2 * asp * TEXT_ROWS_ALL * 256;                    // ширина ёлки 2R -> 8
  CRGB bg(t.bg[0], t.bg[1], t.bg[2]), fg(t.fg[0], t.fg[1], t.fg[2]);

  for (uint16_t i = 0; i < cfg.ledCount; i++) {
    // квадрат лампы: ряд снизу и столбец; строка шрифта: 0 - верх
    int k = (int)map3d.xyz[i][1] * TEXT_ROWS_ALL >> 8;
    int r = TEXT_BOTTOM_ROWS + FONT_ROWS - 1 - k;
    int32_t c;   // столбец, 1/256
    if (map3d.mode == MAP_FLAT) c = (int32_t)map3d.xyz[i][0] * colsFlat >> 8;
    else c = (int32_t)(byte)(128 - ledAngle[i]) * colsTurn >> 8;   // спереди - середина, шов сзади
    c = ((c + pos) % period) >> 8;
    CRGB color = textPix(c, r) >= 8 ? fg : bg;
    if (fade) leds[i] = blend(leds[i], color, 40);
    else leds[i] = color;
  }
}
