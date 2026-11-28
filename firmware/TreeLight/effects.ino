// ================== ЭФФЕКТЫ ==================
/*
  Номер эффекта = палитра + тип * PALETTE_COUNT (как в приложении).
  Координаты из карты (map3d): x слева направо, y снизу вверх, z к зрителю,
  ledAngle - угол вокруг ствола. Без калибровки используется "типовая ёлка"
  (спираль по конусу), поэтому эффекты выглядят прилично и до калибровки.

  Типы:
    0 Огонь          - языки пламени снизу вверх. Масштаб: высота пламени
    1 Радуга вверх   - полосы палитры поднимаются. Масштаб: ширина полос
    2 Вращение       - палитра вращается вокруг ствола (в плоском режиме - слева направо). Масштаб: ширина полос
    3 Спираль        - винтовые полосы вокруг ёлки. Масштаб: шаг спирали
    4 Облака         - объёмный шум Перлина. Масштаб: размер облаков
  У 1-4 масштаб - 33 ступени: от 16 палитр на кадр (мелко) до 1/16 палитры (крупно), середина - 1 палитра.
    5 Сканер         - светлая горизонтальная полоса ездит вверх-вниз
    6 Мерцание       - случайные вспышки. Масштаб: плотность
  Скорость: -20..+20 (в протоколе 128 + уровень), 0 - стоит, знак - направление.
*/

void effects() {
  static Timer effTmr(30);
  static byte prevEff = 255;
  static byte fadeCount = 0;
  static uint32_t tfp = 0;  // "время" эффекта, 1/16 шага; беззнаковое - переполнение безопасно
  if (!effTmr.ready()) return;

  byte eff = forceTmr.state() ? forceEff : cfg.curEff;
  if (eff >= PROG_TOTAL) eff = 0;
  if (eff != prevEff) {     // плавный переход за 25 кадров
    prevEff = eff;
    fadeCount = 25;
  }
  if (eff >= EFF_TOTAL) {   // бегущая строка - text.ino
    textFrame(eff - EFF_TOTAL, fadeCount);
    if (fadeCount) fadeCount--;
    stripShow(cfg.bright);
    return;
  }
  byte type = eff / PALETTE_COUNT;
  CRGBPalette16& pal = paletteArr[eff % PALETTE_COUNT];
  byte scale = effs[eff].scale;
  // скорость: байт = 128 + уровень; 0 - стоит, знак - направление.
  // Пределы: огонь ±16, радуга/вращение/спираль/облака ±8, сканер ±16, мерцание 0..20.
  // Квадратичная шкала: на малых уровнях темп меняется плавно.
  int maxLevel = type == 0 || type == 5 ? 16 : (type <= 4 ? 8 : 20);
  int level = constrain((int)effs[eff].speed - 128, -maxLevel, maxLevel);
  tfp += (uint32_t)(level * abs(level) * 2);   // 1 -> 1/8 шага за кадр, 8 -> 8, 16 -> 32; минус - назад
  uint16_t t = (uint16_t)(tfp >> 4);
  // масштаб полос (радуга, вращение, спираль): 33 ступени по четверти октавы,
  // от 16 палитр на кадр (масштаб 0) через 1 палитру (128) до 1/16 палитры (255)
  byte step = (scale + 4) >> 3;                                            // 0..32
  uint32_t rep = (uint32_t)(256.0f * powf(2.0f, 4.0f - step / 4.0f));     // повторов * 256: 4096 .. 16
  // облака: размер пятна, тоже 33 ступени: от мелкой ряби до очень крупных
  uint16_t cloud = (uint16_t)(16.0f * powf(2.0f, 5.0f - 5.0f * step / 32.0f));   // множитель * 16: 512 .. 16
  // спираль: перевод "угол x радиус" и "x" в единицы высоты по пропорциям ёлки (aspect = R/H*255)
  int32_t spiralK3 = (int32_t)mapx.aspect * 3166 / 1000;   // 3D: дуга = r * угол * 2pi * R/H
  int32_t spiralKf = (int32_t)mapx.aspect * 2016 / 1000;   // плоская: x в долях полуширины

  for (uint16_t i = 0; i < cfg.ledCount; i++) {
    byte x = map3d.xyz[i][0];
    byte y = map3d.xyz[i][1];
    byte z = map3d.xyz[i][2];
    byte a = ledAngle[i];
    CRGB color;

    switch (type) {
      case 0: {   // огонь: шум поднимается, к верху гаснет
          byte noise = inoise8(x * 3, y * 2 - t * 2, z * 3 + (t >> 1));
          uint16_t fade = (uint16_t)y * (300 - scale) / 256;
          byte heat = qsub8(noise, min(fade, (uint16_t)255));
          color = ColorFromPalette(pal, min(255, heat * 9 / 8), 255, LINEARBLEND);
        }
        break;
      case 1:     // радуга вверх: палитра rep раз на высоту ёлки
        color = ColorFromPalette(pal, (byte)(((uint32_t)y * rep >> 8) - t), 255, LINEARBLEND);
        break;
      case 2:     // вращение: палитра rep раз на оборот вокруг ствола
        color = ColorFromPalette(pal, (byte)(((uint32_t)a * rep >> 8) + t), 255, LINEARBLEND);
        break;
      case 3: {   // спираль под 45°: координата вдоль винта = высота + длина дуги вокруг ствола
          // (в одних единицах - по пропорциям ёлки mapx.aspect). Шов - сзади ёлки (угол 128).
          int32_t u;
          if (map3d.mode == MAP_FLAT) u = (int32_t)y * 256 + ((int32_t)x - 128) * spiralKf;
          else u = (int32_t)y * 256 + (int32_t)ledRadius[i] * (int8_t)a * spiralK3 / 64;
          color = ColorFromPalette(pal, (byte)((u * (int32_t)rep >> 16) + t), 255, LINEARBLEND);
        }
        break;
      case 4:     // облака
        color = ColorFromPalette(pal, inoise8((uint32_t)x * cloud >> 4, (uint32_t)y * cloud >> 4, ((uint32_t)z * cloud >> 4) + t * 2), 255, LINEARBLEND);
        break;
      case 5: {   // сканер
          byte pos = sin8(t);
          byte d = abs((int)y - pos);
          byte w = scale / 4 + 8;
          byte v = d < w ? 255 - d * 255 / w : 0;
          color = ColorFromPalette(pal, y + (t >> 2), 255, LINEARBLEND);
          color.nscale8(max(v, (byte)25));
        }
        break;
      default:    // мерцание
        color = leds[i];
        if (level == 0) break;                     // скорость 0 - картинка замирает
        color.fadeToBlackBy(abs(level) * 2 + 2);   // скорость - как быстро гаснут вспышки (знак не важен)
        if (random16() < (uint16_t)(scale + 4) * 4) {
          color = ColorFromPalette(pal, random8(), 255, LINEARBLEND);
        }
        break;
    }
    if (fadeCount && type != 6) leds[i] = blend(leds[i], color, 40);
    else leds[i] = color;
  }
  if (fadeCount) fadeCount--;
  stripShow(cfg.bright);
}

// есть ли что показывать под номером i (пустые тексты пропускаются)
bool progExists(byte i) {
  return i < EFF_TOTAL || (i < PROG_TOTAL && texts[i - EFF_TOTAL].len);
}
bool progFav(byte i) {
  if (i < EFF_TOTAL) return effs[i].fav;
  return progExists(i) && texts[i - EFF_TOTAL].fav;
}

// manual = true - "следующий" с кнопки или из приложения; false - автосмена по таймеру
void switchEff(bool manual) {
  bool anyFav = false;
  for (byte i = 0; i < PROG_TOTAL; i++) {
    if (progFav(i)) {
      anyFav = true;
      break;
    }
  }
  if (!anyFav) {
    if (!manual) return;   // звёздочек нет - автосмене не из чего выбирать, остаёмся на текущем
    do {
      if (++cfg.curEff >= PROG_TOTAL) cfg.curEff = 0;
    } while (!progExists(cfg.curEff));
  } else if (cfg.rndCh) {
    byte prev = cfg.curEff;
    for (byte k = 0; k < 50; k++) {
      cfg.curEff = random(0, PROG_TOTAL);
      if (progFav(cfg.curEff) && cfg.curEff != prev) break;
    }
    while (!progFav(cfg.curEff)) {
      if (++cfg.curEff >= PROG_TOTAL) cfg.curEff = 0;
    }
  } else {
    do {
      if (++cfg.curEff >= PROG_TOTAL) cfg.curEff = 0;
    } while (!progFav(cfg.curEff));
  }
  EEcfg.update();
  notifyState(nullptr);
}

// ================== ГЕОМЕТРИЯ ==================
// угол вокруг ствола: 0 - к зрителю, растёт по часовой стрелке (если смотреть сверху)
void updateGeometry() {
  uint16_t n = cfg.ledCount;
  if (map3d.mode == MAP_NONE) {
    // типовая ёлка: спираль по конусу, ~8 витков снизу вверх
    for (uint16_t i = 0; i < n; i++) {
      float t = n > 1 ? (float)i / (n - 1) : 0;
      float r = 1.0f - t * 0.9f;
      float ang = t * 8 * TWO_PI;
      map3d.xyz[i][0] = 128 + r * 120 * sinf(ang);
      map3d.xyz[i][1] = t * 255;
      map3d.xyz[i][2] = 128 + r * 120 * cosf(ang);
    }
  }
  for (uint16_t i = 0; i < n; i++) {
    if (map3d.mode == MAP_FLAT) {
      ledAngle[i] = map3d.xyz[i][0];
      ledRadius[i] = abs((int)map3d.xyz[i][0] - 128);
    } else {
      float dx = (int)map3d.xyz[i][0] - 128;
      float dz = (int)map3d.xyz[i][2] - 128;
      float ang = atan2f(-dx, dz);                // -pi..pi
      ledAngle[i] = (byte)(int)(ang * 128 / PI + 256.5f);   // 0 - к зрителю
      ledRadius[i] = (byte)min(127.0f, sqrtf(dx * dx + dz * dz));
    }
  }
  textMeasure();   // text.ino: сколько ламп по высоте - по карте
}
