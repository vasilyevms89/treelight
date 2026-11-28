// Бегущая строка: текст <-> номера символов шрифта и картинка строки для предпросмотра.
// Шрифт - тот же, что в прошивке (font_data.dart / font.h, генерирует tools/make_font.py).

import 'dart:typed_data';

import 'font_data.dart';

/// Номер в общем списке эффектов, под которым гирлянда показывает текст [slot].
int textProgram(int slot, int effectCount) => effectCount + slot;

/// Текст -> номера символов. Символы, которых нет в шрифте, пропускаются и
/// возвращаются отдельно, чтобы показать предупреждение.
(List<int>, Set<String>) textToGlyphs(String text, {int maxLen = 48}) {
  final out = <int>[];
  final bad = <String>{};
  for (final r in text.runes) {
    final ch = String.fromCharCode(r);
    final i = fontCharset.indexOf(ch);
    if (i < 0) {
      bad.add(ch);
    } else if (out.length < maxLen) {
      out.add(i);
    }
  }
  return (out, bad);
}

String glyphsToText(List<int> g) => String.fromCharCodes([
      for (final i in g)
        if (i < fontCharset.length) fontCharset.codeUnitAt(i)
    ]);

/// Строка текста как картинка: столбцы по fontRows яркостей 0..15.
class TextBitmap {
  final List<Uint8List> cols;
  const TextBitmap(this.cols);
  int get width => cols.length;

  factory TextBitmap.of(List<int> glyphs) {
    final cols = <Uint8List>[];
    var x = 0;
    for (final g in glyphs) {
      final start = fontGlyphs[g * 4], w = fontGlyphs[g * 4 + 1], off = fontGlyphs[g * 4 + 2], adv = fontGlyphs[g * 4 + 3];
      while (cols.length < x + adv) {
        cols.add(Uint8List(fontRows));
      }
      for (var c = 0; c < w; c++) {
        final col = x + off + c;
        if (col < 0) continue;
        while (cols.length <= col) {
          cols.add(Uint8List(fontRows));
        }
        for (var r = 0; r < fontRows; r++) {
          final b = fontData[(start + c) * fontColBytes + (r >> 1)];
          final v = r.isEven ? b >> 4 : b & 15;
          if (v > cols[col][r]) cols[col][r] = v;
        }
      }
      x += adv;
    }
    // ширина - сумма шагов, как в прошивке (что вылезло за последний шаг - не показывается)
    if (cols.length > x) cols.removeRange(x, cols.length);
    return TextBitmap(cols);
  }
}
