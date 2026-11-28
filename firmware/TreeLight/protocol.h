// Протокол TreeLight v1 (подробно - docs/PROTOCOL.md)
// Кадр: 'T' 'L' LEN DATA[LEN], LEN = 1..TL_MAX_PAYLOAD, DATA[0] - команда.
// Ответ приходит с тем же кодом команды.
#pragma once

#define TL_PROTO 1
#define TL_MAX_PAYLOAD 128

// общее
#define CMD_INFO 0x01        // -> [01, proto, verMaj, verMin, ledMax lo, hi, chipCount, effTypes, palettes, mapMode, name...]
#define CMD_STATE 0x02       // -> [02, ...состояние, см. fillState()] ; рассылается при изменениях
#define CMD_SET 0x03         // [03, key, val lo, val hi] -> STATE
#define CMD_NEXT 0x04        // следующий эффект -> STATE
#define CMD_PING 0x05        // -> [05]
#define CMD_WIFI_SET 0x06    // [06, ssidLen, ssid..., passLen, pass..., apMode] -> [06, 1] и перезагрузка
#define CMD_REBOOT 0x07      // -> [07] и перезагрузка
#define CMD_DIAG 0x08        // -> [08, причина, exccause, аптайм с (4), heap (2), макс.блок (2), текст причины...]

// ключи CMD_SET
#define KEY_POWER 0
#define KEY_BRIGHT 1
#define KEY_LED_COUNT 2
#define KEY_AUTO 3
#define KEY_RANDOM 4
#define KEY_PERIOD 5
#define KEY_OFF_ON 6
#define KEY_OFF_MIN 7
#define KEY_CHIP 8           // с перезагрузкой
#define KEY_ORDER 9          // + тест цветов
#define KEY_EFFECT 10        // сделать эффект текущим

// эффекты
#define CMD_EFF_GET 0x10     // [10, n] -> [10, n, fav, scale, speed]
#define CMD_EFF_SET 0x11     // [11, n, fav, scale, speed] -> [10, ...]; показывает n 60 с
#define CMD_EFF_PREVIEW 0x12 // [12, n] -> [10, ...]; показывает n 60 с
#define CMD_EFF_FAVS 0x13    // -> [13, count, битовая маска избранных...]
// бегущая строка (1.5+): тексты - "эффекты" с номерами EFF_TOTAL.. (84..91), CMD_EFF_PREVIEW и KEY_EFFECT их принимают
#define CMD_TEXT_GET 0x14    // [14, n] -> [14, n, fav, speed, bgR, bgG, bgB, fgR, fgG, fgB, rows, len, символы...]
#define CMD_TEXT_SET 0x15    // [15, n, fav, speed, bgR, bgG, bgB, fgR, fgG, fgB, 0, len, символы...] -> [14, ...]; показывает 60 с
                             //   rows в ответе: 1.7-1.8 - ламп по высоте (по карте), 1.9 - квадратов по высоте (15), 1.10+ - 12; в SET не используется
                             //   символ - номер в шрифте (font.h / font_data.dart), len <= 48

// калибровка и карта
#define CMD_CAL_BEGIN 0x20   // [20, bright] -> [20]; эффекты стоп, всё погашено
#define CMD_CAL_SHOW 0x21    // [21, seq, mode, a, b, c] -> [21, seq] ПОСЛЕ вывода на ленту
                             //   mode 0: всё погасить; 1: всё зажечь;
                             //   2: шаблон: a = бит, b = инверсия, c = бит на номер;
                             //   3: один светодиод: a lo, b hi
#define CMD_CAL_END 0x22     // [22] -> [22]; выйти из калибровки без сохранения карты
#define CMD_MAP_PUT 0x23     // [23, mode, start lo, hi, count, x,y,z ...] -> [23, mode, start lo, hi, count] (в RAM)
#define CMD_MAP_SAVE 0x24    // [24, mode, aspect?] -> [24, mode]; запись в EEPROM; aspect = R/H*255 (для спирали)
#define CMD_MAP_GET 0x25     // [25, start lo, hi, count] -> [25, start lo, hi, count, x,y,z ...]
#define CMD_MAP_RELOAD 0x26  // [26] -> [26]; вернуть карту из EEPROM (отмена)
#define CMD_TEST 0x27        // [27, kind] -> [27, kind]; 0 цвета, 1 слева направо, 2 снизу вверх,
                             //   3 сзади вперёд, 4 вокруг ствола по часовой (сверху)
