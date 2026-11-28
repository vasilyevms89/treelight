import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/catalog.dart';
import '../models/running_text.dart';
import '../protocol/protocol.dart';
import '../services/device_service.dart';
import 'firmware_page.dart';
import 'texts_page.dart';
import 'widgets/common.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final dev = context.watch<DeviceService>();
    final s = dev.state;
    final on = dev.connected;
    final eff = s.effect;
    final cs = Theme.of(context).colorScheme;
    final favCount = dev.favorites.where((f) => f).length + dev.texts.values.where((t) => t.fav && t.glyphs.isNotEmpty).length;
    final textSlot = eff - effectCount;
    final text = textSlot >= 0 && textSlot < DeviceService.textSlots ? dev.texts[textSlot] : null;
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (on) const FirmwareBanner(),
        Card(
          margin: const EdgeInsets.all(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(children: [
              SwitchListTile(
                secondary: Icon(s.power ? Icons.lightbulb : Icons.lightbulb_outline, color: s.power ? Colors.amber : null, size: 32),
                title: Text(s.power ? 'Гирлянда включена' : 'Гирлянда выключена', style: Theme.of(context).textTheme.titleMedium),
                value: s.power,
                onChanged: on ? dev.setPower : null,
              ),
              LabeledSlider(
                label: 'Яркость',
                value: s.bright,
                min: 5,
                onChanged: on && s.power ? dev.setBright : null,
                format: (v) => '${(v * 100 / 255).round()}%',
              ),
            ]),
          ),
        ),
        if (eff < effectCount)
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.previewing ? 'Сейчас показывается (просмотр)' : 'Сейчас показывается', style: TextStyle(color: cs.outline)),
                const SizedBox(height: 4),
                Text(effectName(eff), style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 10),
                PaletteSwatch(effectPalette(eff)),
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  onPressed: on ? dev.nextEffect : null,
                  icon: const Icon(Icons.skip_next),
                  label: const Text('Следующий эффект'),
                ),
              ]),
            ),
          ),
        if (textSlot >= 0 && textSlot < DeviceService.textSlots)
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.previewing ? 'Сейчас показывается (просмотр)' : 'Сейчас показывается', style: TextStyle(color: cs.outline)),
                const SizedBox(height: 4),
                Text('Бегущая строка', style: Theme.of(context).textTheme.titleLarge),
                if (text != null) Text('«${glyphsToText(text.glyphs)}»', maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.tonalIcon(
                    onPressed: on ? dev.nextEffect : null,
                    icon: const Icon(Icons.skip_next),
                    label: const Text('Следующий'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TextEditorPage(slot: textSlot))),
                    icon: const Icon(Icons.edit),
                    label: const Text('Изменить'),
                  ),
                ]),
              ]),
            ),
          ),
        const SectionTitle('Смена эффектов'),
        SwitchListTile(
          title: const Text('Менять автоматически'),
          subtitle: Text(favCount > 0
              ? 'Перебираются эффекты и тексты со звёздочкой ($favCount шт.)'
              : 'Звёздочек пока нет - отметьте понравившиеся эффекты во вкладке «Эффекты»'),
          value: s.autoSwitch,
          onChanged: on ? dev.setAuto : null,
        ),
        if (s.autoSwitch) ...[
          LabeledSlider(
            label: 'Каждые',
            value: s.period,
            min: 1,
            max: 30,
            onChanged: on ? dev.setPeriod : null,
            format: (v) => '$v мин',
          ),
          SwitchListTile(
            title: const Text('В случайном порядке'),
            value: s.random,
            onChanged: on ? dev.setRandom : null,
          ),
        ],
        const SectionTitle('Таймер выключения'),
        SwitchListTile(
          title: Text(s.offOn ? 'Выключится через ${s.offMin} мин' : 'Выключить по таймеру'),
          subtitle: const Text('Например, на ночь'),
          value: s.offOn,
          onChanged: on ? (v) => dev.setOffTimer(v, s.offMin) : null,
        ),
        LabeledSlider(
          label: 'Через',
          value: s.offMin,
          min: 5,
          max: 240,
          onChanged: on ? (v) => dev.setOffTimer(s.offOn, v) : null,
          format: (v) => v >= 60 ? '${v ~/ 60}ч${v % 60 == 0 ? '' : ' ${v % 60}'}' : '$vм',
        ),
        if (s.mapMode == MapMode.none && on)
          const HelpCard(
            icon: Icons.view_in_ar,
            title: 'Эффекты станут красивее после калибровки',
            lines: ['Сейчас гирлянда считает, что висит ровной спиралью. Откройте вкладку «Карта» - камера телефона за пару минут найдёт, где на ёлке каждая лампочка.'],
          ),
      ],
    );
  }
}

/// Плашка про версию прошивки: старее, чем идёт с приложением, или новее приложения.
class FirmwareBanner extends StatelessWidget {
  const FirmwareBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final dev = context.watch<DeviceService>();
    final ver = dev.info?.version ?? '?';
    final (lm, ln) = DeviceService.latestFirmware;
    final news = [
      if (!dev.hasDiag) 'причина перезагрузок, спираль под 45°',
      if (!dev.hasText) 'бегущая строка',
      if (dev.hasText && !dev.fwAtLeast(1, 7)) 'новый шрифт бегущей строки: точка шрифта - лампа',
      if (dev.hasText && !dev.fwAtLeast(1, 9)) 'бегущая строка крупнее и жирнее: во всю высоту ёлки',
      if (!dev.fwAtLeast(1, 10)) 'полоска прогресса на ленте при обновлении',
    ];
    if (dev.firmwareOutdated) {
      return Card(
        margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        color: Theme.of(context).colorScheme.tertiaryContainer,
        child: ListTile(
          leading: const Icon(Icons.system_update),
          title: Text('Прошивка $ver - есть $lm.$ln'),
          subtitle: Text(news.isEmpty
              ? 'Обновите прошивку: файл .bin собирается из папки firmware архива с приложением.'
              : 'После обновления появятся: ${news.join(', ')}.'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const FirmwarePage())),
        ),
      );
    }
    if (dev.firmwareNewer) {
      return Card(
        margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: ListTile(
          leading: const Icon(Icons.info_outline),
          title: Text('Прошивка $ver новее приложения'),
          subtitle: const Text('Обновите приложение: новые возможности прошивки в нём пока не видны. Всё остальное работает.'),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}
