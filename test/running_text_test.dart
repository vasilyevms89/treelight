// Бегущая строка: шрифт и перевод текста.
import 'package:flutter_test/flutter_test.dart';
import 'package:treelight/models/font_data.dart';
import 'package:treelight/models/running_text.dart';

void main() {
  test('шрифт: 168 символов, данные на месте', () {
    expect(fontCharset.length, 168);
    expect(fontGlyphs.length, fontCharset.length * 4);
    expect(fontRows, 8);
    expect(fontData.length % fontColBytes, 0);
  });

  test('номера символов как в прошивке (glyphOf)', () {
    expect(fontCharset.indexOf(' '), 0);
    expect(fontCharset.indexOf('A'), 33);
    expect(fontCharset.indexOf('А'), 95); // кириллица с 95
    expect(fontCharset.indexOf('я'), 158);
    expect(fontCharset.indexOf('Ё'), 159);
    expect(fontCharset.indexOf('°'), 167);
  });

  test('текст туда и обратно, лишние символы - отдельно', () {
    final (g, bad) = textToGlyphs('Ёлка 2026! 🎄');
    expect(glyphsToText(g), 'Ёлка 2026! ');
    expect(bad, {'🎄'});
    expect(textToGlyphs('a' * 60).$1.length, 48);
  });

  test('картинка строки: ширина - сумма шагов, есть яркие пиксели', () {
    final (g, _) = textToGlyphs('[концентрация]');
    final b = TextBitmap.of(g);
    var adv = 0;
    for (final i in g) {
      adv += fontGlyphs[i * 4 + 3];
    }
    expect(b.width, adv);
    expect(b.cols.any((c) => c.any((v) => v == 15)), isTrue);
  });
}
