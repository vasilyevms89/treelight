import 'package:flutter/material.dart';

import '../../models/palettes.dart';

/// Карточка с подсказкой: что делать пользователю.
class HelpCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final List<String> lines;
  final Widget? action;
  const HelpCard({super.key, this.icon = Icons.lightbulb_outline, required this.title, this.lines = const [], this.action});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: cs.secondaryContainer,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(icon, color: cs.onSecondaryContainer),
              const SizedBox(width: 12),
              Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(color: cs.onSecondaryContainer))),
            ]),
            for (final l in lines)
              Padding(
                padding: const EdgeInsets.only(top: 8, left: 36),
                child: Text(l, style: TextStyle(color: cs.onSecondaryContainer)),
              ),
            if (action != null) Padding(padding: const EdgeInsets.only(top: 12, left: 36), child: action!),
          ],
        ),
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  final String text;
  const SectionTitle(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );
}

/// Полоска с цветами палитры.
class PaletteSwatch extends StatelessWidget {
  final int palette;
  final double height;
  const PaletteSwatch(this.palette, {super.key, this.height = 14});
  @override
  Widget build(BuildContext context) => Container(
        height: height,
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(height / 2), gradient: palettes[palette].gradient),
      );
}

/// Слайдер, отправляющий значение при движении (сервис сам ограничивает частоту).
class LabeledSlider extends StatelessWidget {
  final String label;
  final int value;
  final int min, max;
  final ValueChanged<int>? onChanged;
  final String Function(int)? format;
  final int? divisions; // шаги ползунка (null - плавно)
  const LabeledSlider({super.key, required this.label, required this.value, this.min = 0, this.max = 255, this.onChanged, this.format, this.divisions});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          SizedBox(width: 110, child: Text(label)),
          Expanded(
            child: Slider(
              value: value.clamp(min, max).toDouble(),
              min: min.toDouble(),
              max: max.toDouble(),
              divisions: divisions,
              onChanged: onChanged == null ? null : (v) => onChanged!(v.round()),
            ),
          ),
          SizedBox(width: 44, child: Text(format?.call(value) ?? '$value', textAlign: TextAlign.end)),
        ]),
      );
}

Future<bool> confirm(BuildContext context, String title, String text, {String ok = 'Да'}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(text),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ok)),
      ],
    ),
  );
  return r == true;
}
