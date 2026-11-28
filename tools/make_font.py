#!/usr/bin/env python3
"""
Шрифт бегущей строки -> firmware/TreeLight/font.h и app/lib/models/font_data.dart
(одни и те же данные: предпросмотр в приложении совпадает с ёлкой).

Шрифт рисованный (по умолчанию жирный: вертикальные штрихи в 2 точки), 8 строк: прописные и цифры - 7 (строки 0-6), строчные - 5 (строки 2-6,
ширина 4: пропорция 4:5), хвосты «у», «р», «д», «ц» - строка 7. Рисунок букв - font/px8.py:
правьте точки там и запустите
  python make_font.py
Формат: столбец глифа - FONT_COLBYTES байт, по 4 бита на строку (0 или 15).
"""
import base64
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(HERE, 'font'))
import px8  # noqa: E402

ROWS = px8.ROWS
BOLD = True   # жирный: вертикальные штрихи в 2 точки (тонкий на ёлке рассыпается). False - тонкий
COLBYTES = (ROWS + 1) // 2
CHARSET = (''.join(chr(c) for c in range(32, 127)) +
           ''.join(chr(c) for c in range(0x410, 0x450)) + 'Ёё№«»—–…°')


def main():
    data = bytearray()
    table = []
    for ch in CHARSET:
        g = px8.bold_glyph(ch) if BOLD else px8.glyph(ch)
        w = len(g[0])
        blank = ch == ' '
        table.append((len(data) // COLBYTES, 0 if blank else w, 0, w + 1))   # шаг = ширина + 1 пустой столбец
        if blank:
            continue
        for x in range(w):
            col = [15 if g[y][x] else 0 for y in range(ROWS)] + [0] * (COLBYTES * 2 - ROWS)
            for k in range(0, COLBYTES * 2, 2):
                data.append(col[k] << 4 | col[k + 1])

    h = ['// Сгенерировано tools/make_font.py из tools/font/px8.py. Не править руками.',
         f'// {len(CHARSET)} символов, {ROWS} строк. Символ - номер в наборе (приложение - font_data.dart).',
         '#pragma once',
         f'#define FONT_ROWS {ROWS}',
         f'#define FONT_COLBYTES {COLBYTES}',
         f'#define FONT_GLYPHS {len(CHARSET)}',
         '// столбец глифа: FONT_COLBYTES байт, строки сверху вниз, старшая тетрада - верхняя строка',
         'const uint8_t fontData[] PROGMEM = {']
    for i in range(0, len(data), 24):
        h.append('  ' + ', '.join(str(b) for b in data[i:i + 24]) + ',')
    h.append('};')
    h.append('// на глиф: первый столбец (lo, hi), ширина, сдвиг (int8), шаг')
    h.append('const uint8_t fontGlyphs[] PROGMEM = {')
    for i in range(0, len(table), 6):
        h.append('  ' + ', '.join(f'{s & 255}, {s >> 8}, {w}, {o & 255}, {a}' for s, w, o, a in table[i:i + 6]) + ',')
    h.append('};')
    with open(os.path.join(ROOT, 'firmware', 'TreeLight', 'font.h'), 'w', encoding='utf-8') as f:
        f.write('\n'.join(h) + '\n')

    esc = CHARSET.replace('\\', '\\\\').replace("'", "\\'").replace('$', '\\$')
    gl = ', '.join(f'{s}, {w}, {o}, {a}' for s, w, o, a in table)
    d = ['// Сгенерировано tools/make_font.py из tools/font/px8.py. Не править руками.',
         '// Тот же шрифт, что в прошивке (font.h): предпросмотр бегущей строки.',
         "import 'dart:convert';",
         "import 'dart:typed_data';",
         '',
         f'const int fontRows = {ROWS};',
         f'const int fontColBytes = {COLBYTES};',
         '',
         '/// Символы шрифта; номер символа - то, что передаётся в гирлянду.',
         f"const String fontCharset = '{esc}';",
         '',
         '/// На глиф: первый столбец, ширина, сдвиг от точки начала, шаг.',
         f'const List<int> fontGlyphs = [{gl}];',
         '',
         f'/// Столбцы: {COLBYTES} байт, {ROWS} строк по 4 бита сверху вниз.',
         f"final Uint8List fontData = base64.decode('{base64.b64encode(bytes(data)).decode()}');",
         '']
    with open(os.path.join(ROOT, 'app', 'lib', 'models', 'font_data.dart'), 'w', encoding='utf-8') as f:
        f.write('\n'.join(d))
    print(f'{len(CHARSET)} символов, {len(data) // COLBYTES} столбцов, {len(data)} байт')
    rows = [[] for _ in range(ROWS)]
    for ch in '[концентрация]':
        g = px8.bold_glyph(ch) if BOLD else px8.glyph(ch)
        for y in range(ROWS):
            rows[y] += g[y] + [0]
    for row in rows:
        print(''.join('#' if v else '.' for v in row))


if __name__ == '__main__':
    main()
