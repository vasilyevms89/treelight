// Бегущая строка: список текстов и редактор (прошивка 1.5+).

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../models/catalog.dart';
import '../models/font_data.dart';
import '../models/running_text.dart';
import '../protocol/protocol.dart';
import '../services/device_service.dart';
import 'widgets/common.dart';

/// Готовые цвета: название и RGB.
const List<(String, List<int>)> presetColors = [
  ('Белый', [255, 255, 255]),
  ('Тёплый белый', [255, 170, 80]),
  ('Красный', [255, 0, 0]),
  ('Оранжевый', [255, 90, 0]),
  ('Жёлтый', [255, 200, 0]),
  ('Зелёный', [0, 200, 0]),
  ('Бирюзовый', [0, 200, 180]),
  ('Синий', [0, 40, 255]),
  ('Фиолетовый', [140, 0, 255]),
  ('Розовый', [255, 40, 120]),
  ('Тёмно-бирюзовый', [8, 49, 66]),
  ('Чёрный (не горит)', [0, 0, 0]),
];

Color rgb(List<int> c) => Color.fromARGB(255, c[0], c[1], c[2]);

class TextsPage extends StatelessWidget {
  const TextsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final dev = context.watch<DeviceService>();
    final cur = dev.state.effect;
    return Scaffold(
      appBar: AppBar(title: const Text('Бегущая строка')),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        const HelpCard(
          icon: Icons.text_fields,
          title: 'Как это работает',
          lines: [
            'Текст едет по кругу вокруг ёлки. Нажмите на строку, чтобы изменить текст, цвета и скорость - гирлянда сразу покажет результат.',
            'Звёздочка - текст участвует в автоматической смене вместе с эффектами.',
            'Ёлка по высоте делится на 12 квадратов: снизу 2 - фон, над ними 8 - буквы, сверху 2 - фон. Лампа горит цветом букв, если её квадрат - точка буквы.',
            'Букв по кругу видно немного (на 300 лампах - 2-3), поэтому лучше короткие слова и медленная скорость.',
          ],
        ),
        for (var i = 0; i < DeviceService.textSlots; i++) _slotTile(context, dev, i, cur == effectCount + i),
      ]),
    );
  }

  Widget _slotTile(BuildContext context, DeviceService dev, int i, bool current) {
    final t = dev.texts[i] ?? TextParams(i);
    final text = glyphsToText(t.glyphs);
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      shape: current ? RoundedRectangleBorder(side: BorderSide(color: Theme.of(context).colorScheme.primary, width: 2), borderRadius: BorderRadius.circular(12)) : null,
      child: ListTile(
        leading: IconButton(
          tooltip: t.fav ? 'Убрать из автосмены' : 'В автосмену',
          icon: Icon(t.fav ? Icons.star : Icons.star_border, color: t.fav ? Colors.amber : null),
          onPressed: dev.connected && text.isNotEmpty ? () => dev.saveText(t.copyWith(fav: !t.fav)) : null,
        ),
        title: Text(text.isEmpty ? 'Текст ${i + 1}: пусто' : text, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Row(children: [
          _Dot(rgb(t.fg)),
          const Text(' на '),
          _Dot(rgb(t.bg)),
          if (current) const Text('   сейчас показывается'),
        ]),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TextEditorPage(slot: i))),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  final Color color;
  const _Dot(this.color);
  @override
  Widget build(BuildContext context) => Container(
        width: 16,
        height: 16,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: Colors.grey)),
      );
}

class TextEditorPage extends StatefulWidget {
  final int slot;
  const TextEditorPage({super.key, required this.slot});
  @override
  State<TextEditorPage> createState() => _TextEditorPageState();
}

class _TextEditorPageState extends State<TextEditorPage> {
  late TextParams _t;
  late final TextEditingController _ctrl;
  Set<String> _bad = {};
  late final DeviceService _dev;

  @override
  void initState() {
    super.initState();
    _dev = context.read<DeviceService>();
    _t = _dev.texts[widget.slot] ?? TextParams(widget.slot);
    _ctrl = TextEditingController(text: glyphsToText(_t.glyphs));
    // сразу показать этот текст на ёлке
    if (_t.glyphs.isNotEmpty) _dev.previewEffect(effectCount + widget.slot);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _update(TextParams t) {
    setState(() => _t = t);
    _dev.saveText(t, throttle: true);
  }

  void _onText(String s) {
    final (g, bad) = textToGlyphs(s, maxLen: DeviceService.textLen);
    setState(() => _bad = bad);
    _update(_t.copyWith(glyphs: g, fav: g.isEmpty ? false : _t.fav));
  }

  @override
  Widget build(BuildContext context) {
    final dev = context.watch<DeviceService>();
    final on = dev.connected;
    final level = (_t.speed - 128).clamp(-8, 8).toInt();
    return Scaffold(
      appBar: AppBar(title: Text('Текст ${widget.slot + 1}')),
      body: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            controller: _ctrl,
            maxLength: DeviceService.textLen,
            enabled: on,
            decoration: const InputDecoration(labelText: 'Текст', hintText: 'Например: С Новым годом!', border: OutlineInputBorder()),
            onChanged: _onText,
          ),
        ),
        if (_bad.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text('Этих символов нет в шрифте, они пропущены: ${_bad.join(' ')}',
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextPreview(params: _t, rows: 12),
        ),
        const SectionTitle('Цвет букв'),
        ColorEditor(value: _t.fg, onChanged: on ? (c) => _update(_t.copyWith(fg: c)) : null),
        const SectionTitle('Цвет фона'),
        ColorEditor(value: _t.bg, onChanged: on ? (c) => _update(_t.copyWith(bg: c)) : null),
        const SectionTitle('Движение'),
        LabeledSlider(
          label: 'Скорость',
          value: level,
          min: -8,
          max: 8,
          divisions: 16,
          format: (v) => v == 0 ? 'стоит' : (v > 0 ? '←$v' : '→${-v}'),
          onChanged: on ? (v) => _update(_t.copyWith(speed: 128 + v)) : null,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            'Ёлка по высоте - 12 квадратов, по кругу - квадраты той же ширины. Снизу 2 квадрата - фон, над ними 8 - буквы, сверху 2 - фон. '
            'Квадрат крупнее шага ламп: в него попадает 2-3 лампы, и буквы не рассыпаются.',
            style: TextStyle(color: Theme.of(context).colorScheme.outline),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: on && _t.glyphs.isNotEmpty ? () => dev.previewEffect(effectCount + widget.slot) : null,
                icon: const Icon(Icons.visibility),
                label: const Text('Показать'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                onPressed: on && _t.glyphs.isNotEmpty ? () => dev.makeCurrent(effectCount + widget.slot) : null,
                icon: const Icon(Icons.check),
                label: const Text('Сделать текущим'),
              ),
            ),
          ]),
        ),
        CheckboxListTile(
          value: _t.fav,
          onChanged: on && _t.glyphs.isNotEmpty ? (v) => _update(_t.copyWith(fav: v ?? false)) : null,
          title: const Text('Участвует в автосмене'),
          secondary: Icon(_t.fav ? Icons.star : Icons.star_border, color: _t.fav ? Colors.amber : null),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text('Изменения сохраняются в гирлянде сразу.'),
        ),
      ]),
    );
  }
}

/// Готовые цвета + ползунки «Красный», «Зелёный», «Синий».
class ColorEditor extends StatelessWidget {
  final List<int> value;
  final ValueChanged<List<int>>? onChanged;
  const ColorEditor({super.key, required this.value, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (name, c) in presetColors)
            Tooltip(
              message: name,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onChanged == null ? null : () => onChanged!(List.of(c)),
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: rgb(c),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _same(c, value) ? cs.primary : cs.outline,
                      width: _same(c, value) ? 3 : 1,
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 4),
      for (var k = 0; k < 3; k++)
        LabeledSlider(
          label: const ['Красный', 'Зелёный', 'Синий'][k],
          value: value[k],
          onChanged: onChanged == null
              ? null
              : (v) {
                  final c = List.of(value);
                  c[k] = v;
                  onChanged!(c);
                },
        ),
    ]);
  }

  static bool _same(List<int> a, List<int> b) => a[0] == b[0] && a[1] == b[1] && a[2] == b[2];
}

/// Предпросмотр: «развёртка» ёлки, как гирлянда рисует строку: по высоте - лампы
/// одного прохода гирлянды, по ширине - столбики ламп (примерно то, что видно спереди).
class TextPreview extends StatefulWidget {
  final TextParams params;
  final int rows; // ламп по высоте
  const TextPreview({super.key, required this.params, this.rows = 16});
  @override
  State<TextPreview> createState() => _TextPreviewState();
}

class _TextPreviewState extends State<TextPreview> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  double _pos = 0; // столбцов
  Duration _last = Duration.zero;
  TextBitmap _bmp = const TextBitmap([]);
  List<int> _glyphs = const [];

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
  }

  void _tick(Duration t) {
    final dt = (t - _last).inMicroseconds / 1e6;
    _last = t;
    final level = (widget.params.speed - 128).clamp(-8, 8).toInt();
    // как в прошивке: level*(|level|+4)/256 столбца за кадр 30 мс
    final perSec = level * (level.abs() + 4) / 256 / 0.03;
    final period = _bmp.width + 8;
    setState(() => _pos = (_pos + perSec * dt) % period);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!identical(_glyphs, widget.params.glyphs)) {
      _glyphs = widget.params.glyphs;
      _bmp = TextBitmap.of(_glyphs);
    }
    return AspectRatio(
      aspectRatio: 1.6,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: CustomPaint(painter: _PreviewPainter(_bmp, widget.params, _pos, widget.rows)),
      ),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  final TextBitmap bmp;
  final TextParams p;
  final double pos;
  final int rows;
  _PreviewPainter(this.bmp, this.p, this.pos, this.rows);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black);
    // как в прошивке (text.ino): квадраты снизу 0-1 - фон, 2..9 - строки шрифта 7..0, выше - фон
    final cell = size.height / rows;
    final cols = (size.width / cell).floor();
    final period = bmp.width + 8;
    final bg = rgb(p.bg), fg = rgb(p.fg);
    final on = Paint()..color = fg, off = Paint()..color = bg;
    for (var y = 0; y < rows; y++) {
      final fr = fontRows + 1 - (rows - 1 - y); // y - ряд сверху
      for (var x = 0; x < cols; x++) {
        final fc = ((x + pos) % period).floor();
        final lit = _pix(fc, fr) >= 8; // квадрат - точка буквы или нет, без полутонов
        canvas.drawCircle(Offset((x + 0.5) * cell, (y + 0.5) * cell), cell * 0.38, lit ? on : off);
      }
    }
  }

  int _pix(int c, int r) {
    if (r < 0 || r >= fontRows || c < 0 || c >= bmp.width) return 0;
    return bmp.cols[c][r];
  }

  @override
  bool shouldRepaint(_PreviewPainter old) => true;
}
