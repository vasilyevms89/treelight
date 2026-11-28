import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/catalog.dart';
import '../models/palettes.dart';
import '../protocol/protocol.dart';
import '../services/device_service.dart';
import 'texts_page.dart';
import 'widgets/common.dart';

class EffectsPage extends StatelessWidget {
  const EffectsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final dev = context.watch<DeviceService>();
    final cur = dev.state.effect;
    final is3d = dev.state.mapMode == MapMode.wall || dev.state.mapMode == MapMode.room;
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        const HelpCard(
          icon: Icons.touch_app,
          title: 'Как выбрать эффект',
          lines: [
            'Нажмите на палитру - гирлянда сразу покажет эффект (на минуту), откроются настройки.',
            'Понравился - поставьте звёздочку: в автоматической смене участвуют только эффекты со звёздочкой. Пока звёздочек нет, гирлянда показывает один выбранный эффект.',
          ],
        ),
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: ListTile(
            leading: const Icon(Icons.text_rotation_none),
            title: const Text('Бегущая строка'),
            subtitle: Text(dev.hasText
                ? 'Свой текст по кругу вокруг ёлки: цвета, скорость'
                : 'Нужна прошивка 1.5 или новее (Настройки → Обновить прошивку)'),
            trailing: const Icon(Icons.chevron_right),
            enabled: dev.hasText,
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TextsPage())),
          ),
        ),
        for (var t = 0; t < effectTypes.length; t++)
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(effectTypes[t].name, style: Theme.of(context).textTheme.titleMedium)),
                  if (effectTypes[t].shines3d && !is3d)
                    const Tooltip(message: 'Полностью раскрывается с 3D-картой', child: Icon(Icons.view_in_ar, size: 18)),
                ]),
                Text(effectTypes[t].hint, style: TextStyle(color: Theme.of(context).colorScheme.outline)),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (var p = 0; p < paletteCount; p++) _PaletteChip(type: t, palette: p, current: cur == effectIndex(t, p)),
                ]),
              ]),
            ),
          ),
      ],
    );
  }
}

class _PaletteChip extends StatelessWidget {
  final int type, palette;
  final bool current;
  const _PaletteChip({required this.type, required this.palette, required this.current});

  @override
  Widget build(BuildContext context) {
    final dev = context.read<DeviceService>();
    final idx = effectIndex(type, palette);
    final fav = idx < dev.favorites.length ? dev.favorites[idx] : false;
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () {
        dev.previewEffect(idx);
        showModalBottomSheet(context: context, showDragHandle: true, builder: (_) => EffectEditor(index: idx));
      },
      child: Container(
        width: 96,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: current ? cs.primary : cs.outlineVariant, width: current ? 2 : 1),
        ),
        child: Column(children: [
          PaletteSwatch(palette, height: 12),
          const SizedBox(height: 4),
          Row(children: [
            Expanded(child: Text(palettes[palette].name, style: const TextStyle(fontSize: 11), overflow: TextOverflow.ellipsis)),
            Icon(fav ? Icons.star : Icons.star_border, size: 14, color: fav ? Colors.amber : cs.outline),
          ]),
        ]),
      ),
    );
  }
}

/// Настройки одного эффекта (нижняя панель).
class EffectEditor extends StatefulWidget {
  final int index;
  const EffectEditor({super.key, required this.index});
  @override
  State<EffectEditor> createState() => _EffectEditorState();
}

class _EffectEditorState extends State<EffectEditor> {
  EffectParams? _p;

  @override
  void initState() {
    super.initState();
    final dev = context.read<DeviceService>();
    _p = dev.effects[widget.index];
    dev.loadEffect(widget.index).then((e) {
      if (mounted && e != null) setState(() => _p = e);
    });
  }

  void _update(EffectParams e) {
    setState(() => _p = e);
    context.read<DeviceService>().saveEffect(e, throttle: true);
  }

  @override
  Widget build(BuildContext context) {
    final dev = context.read<DeviceService>();
    final t = effectType(widget.index);
    final p = _p;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(effectName(widget.index), style: Theme.of(context).textTheme.titleLarge),
          ),
          Padding(padding: const EdgeInsets.all(16), child: PaletteSwatch(effectPalette(widget.index), height: 16)),
          if (p == null)
            const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
          else ...[
            SwitchListTile(
              secondary: Icon(p.fav ? Icons.star : Icons.star_border, color: p.fav ? Colors.amber : null),
              title: const Text('В автоматической смене'),
              value: p.fav,
              onChanged: (v) => _update(EffectParams(p.index, v, p.scale, p.speed)),
            ),
            if (effectTypes[t].scaleKind == ScaleKind.linear)
              LabeledSlider(
                label: effectTypes[t].scaleName,
                value: p.scale,
                onChanged: (v) => _update(EffectParams(p.index, p.fav, v, p.speed)),
              )
            else
              // 33 ступени; влево - мельче, вправо - крупнее
              LabeledSlider(
                label: effectTypes[t].scaleName,
                value: scaleToStep(p.scale),
                min: 0,
                max: 32,
                divisions: 32,
                format: (v) => effectTypes[t].scaleKind == ScaleKind.bands ? bandsLabel(v) : '${v - 16 >= 0 ? '+' : ''}${v - 16}',
                onChanged: (v) => _update(EffectParams(p.index, p.fav, stepToScale(v), p.speed)),
              ),
            // скорость: в гирлянде хранится 128 + уровень; уровень -20..+20, 0 - стоит
            Builder(builder: (_) {
              final et = effectTypes[t];
              final lo = et.speedSigned ? -et.speedMax : 0;
              return LabeledSlider(
                label: 'Скорость',
                value: (p.speed - 128).clamp(lo, et.speedMax),
                min: lo,
                max: et.speedMax,
                divisions: et.speedMax - lo,
                format: (v) => v == 0 ? 'стоп' : (v > 0 ? '+$v' : '−${-v}'),
                onChanged: (v) => _update(EffectParams(p.index, p.fav, p.scale, 128 + v)),
              );
            }),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                  effectTypes[t].speedSigned
                      ? '0 - эффект стоит, плюс и минус - движение в разные стороны.'
                      : '0 - картинка замирает, больше - вспышки гаснут быстрее.',
                  style: const TextStyle(fontSize: 12)),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: FilledButton.icon(
              onPressed: () {
                dev.makeCurrent(widget.index);
                Navigator.pop(context);
              },
              icon: const Icon(Icons.check),
              label: const Text('Оставить этот эффект'),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text('Если просто закрыть - через минуту гирлянда вернётся к прежнему эффекту.', textAlign: TextAlign.center),
          ),
        ]),
      ),
    );
  }
}
