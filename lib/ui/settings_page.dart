import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/catalog.dart';
import '../protocol/protocol.dart';
import '../services/device_service.dart';
import 'firmware_page.dart';
import 'widgets/common.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final dev = context.watch<DeviceService>();
    final s = dev.state;
    final on = dev.connected && !dev.rebooting;
    final chipCount = (dev.info?.chipCount ?? chips.length).clamp(1, chips.length);
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        const SectionTitle('Гирлянда'),
        ListTile(
          leading: const Icon(Icons.format_list_numbered),
          title: const Text('Количество светодиодов'),
          subtitle: Text('${s.ledCount} (максимум ${dev.info?.ledMax ?? '—'})'),
          trailing: const Icon(Icons.edit),
          enabled: on,
          onTap: () => _editCount(context, dev),
        ),
        ListTile(
          leading: const Icon(Icons.memory),
          title: const Text('Тип чипа ленты'),
          subtitle: Text(s.chip < chips.length ? chips[s.chip].name : '${s.chip}'),
          trailing: const Icon(Icons.chevron_right),
          enabled: on,
          onTap: () => _pickChip(context, dev, chipCount),
        ),
        ListTile(
          leading: const Icon(Icons.palette_outlined),
          title: const Text('Порядок цветов'),
          subtitle: Text(s.order < colorOrders.length ? colorOrders[s.order] : '${s.order}'),
          trailing: const Icon(Icons.chevron_right),
          enabled: on,
          onTap: () => _pickOrder(context, dev),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: OutlinedButton.icon(
            onPressed: on ? () => dev.runTest(TestKind.colors) : null,
            icon: const Icon(Icons.science_outlined),
            label: const Text('Тест цветов: красный - зелёный - синий'),
          ),
        ),
        const HelpCard(
          icon: Icons.help_outline,
          title: 'Как понять, что всё настроено',
          lines: [
            'Тест цветов: гирлянда 4 секунды светится по кругу красный, зелёный, синий. Если цвета другие - смените порядок цветов (у WS2811 обычно RGB, у WS2812B - GRB).',
            'Если гирлянда не светится, мерцает или горит «мусором» - тип чипа не тот. После смены типа гирлянда перезагрузится (5-10 секунд).',
          ],
        ),
        const SectionTitle('Сеть'),
        ListTile(
          leading: const Icon(Icons.wifi),
          title: const Text('Wi-Fi гирлянды'),
          subtitle: Text(dev.info?.apMode == true ? 'Работает своей точкой доступа' : 'Подключена к роутеру'),
          trailing: const Icon(Icons.chevron_right),
          enabled: on,
          onTap: () => _wifi(context, dev),
        ),
        const SectionTitle('Об устройстве'),
        ListTile(title: const Text('Имя'), trailing: Text(dev.info?.name ?? '—')),
        ListTile(title: const Text('IP-адрес'), trailing: Text(dev.currentIp ?? '—')),
        ListTile(title: const Text('Версия прошивки'), trailing: Text(dev.info?.version ?? '—')),
        if (on) _DiagTile(dev),
        ListTile(
          leading: const Icon(Icons.system_update_alt),
          title: const Text('Обновить прошивку'),
          subtitle: const Text('По воздуху, файлом .bin'),
          trailing: const Icon(Icons.chevron_right),
          enabled: on,
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const FirmwarePage())),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextButton.icon(
            onPressed: on
                ? () async {
                    if (await confirm(context, 'Перезагрузить гирлянду?', 'Она выключится на несколько секунд.')) {
                      dev.rebooting = true;
                      dev.send([Cmd.reboot]);
                    }
                  }
                : null,
            icon: const Icon(Icons.restart_alt),
            label: const Text('Перезагрузить'),
          ),
        ),
      ],
    );
  }

  Future<void> _editCount(BuildContext context, DeviceService dev) async {
    final ctrl = TextEditingController(text: '${dev.state.ledCount}');
    final v = await showDialog<int>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Количество светодиодов'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: ctrl,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            autofocus: true,
          ),
          const SizedBox(height: 12),
          const Text('Посчитайте лампочки или посмотрите на упаковке. После изменения карту нужно откалибровать заново.'),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(c, int.tryParse(ctrl.text)), child: const Text('Сохранить')),
        ],
      ),
    );
    if (v != null && v > 0) dev.setLedCount(v);
  }

  Future<void> _pickChip(BuildContext context, DeviceService dev, int count) async {
    final v = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Тип чипа'),
        children: [
          for (var i = 0; i < count; i++)
            ListTile(
              selected: i == dev.state.chip,
              title: Text(chips[i].name),
              subtitle: chips[i].hint.isEmpty ? null : Text(chips[i].hint),
              onTap: () => Navigator.pop(c, i),
            ),
          if (count < chips.length)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('RGBW-ленты появятся в списке, если прошивку собрать с FastLED 3.9 или новее.'),
            ),
        ],
      ),
    );
    if (v == null || v == dev.state.chip || !context.mounted) return;
    if (await confirm(context, 'Сменить тип чипа?', 'Новый тип: ${chips[v].name}.\n\nГирлянда сохранит настройку и перезагрузится (5-10 с), приложение переподключится само.', ok: 'Сменить')) {
      dev.setChip(v);
    }
  }

  Future<void> _pickOrder(BuildContext context, DeviceService dev) async {
    final v = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Порядок цветов'),
        children: [
          for (var i = 0; i < colorOrders.length; i++)
            ListTile(
              selected: i == dev.state.order,
              title: Text(colorOrders[i]),
              trailing: i == dev.state.order ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(c, i),
            ),
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Сразу после выбора гирлянда покажет тест: красный - зелёный - синий.'),
          ),
        ],
      ),
    );
    if (v != null) dev.setOrder(v);
  }

  Future<void> _wifi(BuildContext context, DeviceService dev) async {
    final ssid = TextEditingController();
    final pass = TextEditingController();
    final r = await showDialog<int>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Wi-Fi гирлянды'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: ssid, decoration: const InputDecoration(labelText: 'Имя сети (SSID)')),
            TextField(controller: pass, decoration: const InputDecoration(labelText: 'Пароль'), obscureText: true),
            const SizedBox(height: 12),
            const Text('Гирлянда перезагрузится и подключится к этой сети. Телефон тоже должен быть в ней. '
                'Если имя или пароль неверны - гирлянда через 20 секунд включит свою сеть «TreeLight-…».'),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, 2), child: const Text('Без роутера')),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(c, 1), child: const Text('Подключить')),
        ],
      ),
    );
    if (r == null) return;
    final ok = r == 2 ? await dev.setWifi('', '', apMode: true) : await dev.setWifi(ssid.text, pass.text);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok
            ? (r == 2
                ? 'Гирлянда включит свою сеть «TreeLight-…». Подключите к ней телефон.'
                : 'Сохранено. Гирлянда перезагружается.')
            : 'Не удалось отправить настройки'),
      ));
    }
  }
}

/// Причина последней перезагрузки и время работы (прошивка 1.4+).
class _DiagTile extends StatefulWidget {
  final DeviceService dev;
  const _DiagTile(this.dev);
  @override
  State<_DiagTile> createState() => _DiagTileState();
}

class _DiagTileState extends State<_DiagTile> {
  DeviceDiag? _d;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final d = await widget.dev.loadDiag();
    if (mounted) {
      setState(() {
        _d = d;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    if (_loading) return const ListTile(title: Text('Последний запуск'), trailing: Text('…'));
    if (d == null) {
      return const ListTile(title: Text('Последний запуск'), subtitle: Text('Нет данных (нужна прошивка 1.4 или новее)'));
    }
    final (why, hint) = d.explain;
    return ListTile(
      title: Text('Работает ${d.uptimeText}'),
      subtitle: Text('Причина последнего запуска: $why${hint.isEmpty ? '' : '\n$hint'}'),
      isThreeLine: hint.isNotEmpty,
      trailing: IconButton(tooltip: 'Обновить', icon: const Icon(Icons.refresh), onPressed: _load),
    );
  }
}
