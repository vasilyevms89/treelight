import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/device_service.dart';
import 'widgets/common.dart';

/// Поиск и выбор гирлянды. Первый экран, пока ни разу не подключились.
class ConnectPage extends StatelessWidget {
  final bool asPage;
  const ConnectPage({super.key, this.asPage = false});

  @override
  Widget build(BuildContext context) {
    final dev = context.watch<DeviceService>();
    return Scaffold(
      appBar: AppBar(title: Text(asPage ? 'Гирлянды' : 'TreeLight')),
      body: RefreshIndicator(
        onRefresh: dev.search,
        child: ListView(
          children: [
            const SizedBox(height: 8),
            if (dev.searching || dev.connecting)
              const ListTile(
                leading: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)),
                title: Text('Ищу гирлянды в сети…'),
              ),
            for (final d in dev.devices)
              Card(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: ListTile(
                  leading: const Icon(Icons.park),
                  title: Text(d.title),
                  subtitle: Text(d.ip),
                  trailing: dev.connected && dev.currentIp == d.ip ? const Icon(Icons.check_circle, color: Colors.green) : const Icon(Icons.chevron_right),
                  onTap: () async {
                    await dev.select(d.ip);
                    if (asPage && context.mounted && dev.connected) Navigator.pop(context);
                  },
                ),
              ),
            if (!dev.searching && dev.devices.isEmpty) ...[
              const HelpCard(
                icon: Icons.wifi_find,
                title: 'Гирлянда не найдена',
                lines: [
                  '1. Включите гирлянду. Если она мигает синим - она ещё не подключена к Wi-Fi (см. ниже).',
                  '2. Телефон должен быть в той же сети Wi-Fi, что и гирлянда (не в мобильном интернете и не в гостевой сети).',
                  '3. Потяните экран вниз, чтобы поискать ещё раз.',
                ],
              ),
              const HelpCard(
                icon: Icons.settings_input_antenna,
                title: 'Первая настройка гирлянды',
                lines: [
                  'Новая гирлянда мигает синим и создаёт сеть Wi-Fi «TreeLight-…» (пароль 12345678).',
                  'Подключите к ней телефон - откроется страница настройки (если нет - откройте в браузере 192.168.4.1).',
                  'Выберите домашнюю сеть и введите пароль. Гирлянда перезагрузится и подключится к ней.',
                  'Верните телефон в домашнюю сеть и вернитесь сюда.',
                  'Сбросить настройку Wi-Fi: держите кнопку гирлянды нажатой при включении.',
                ],
              ),
            ],
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: dev.searching ? null : dev.search,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Искать снова'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _manual(context, dev),
                    icon: const Icon(Icons.edit),
                    label: const Text('Ввести IP'),
                  ),
                ),
              ]),
            ),
            if (asPage && dev.currentIp != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: TextButton.icon(
                  onPressed: () async {
                    if (await confirm(context, 'Забыть гирлянду?', 'Приложение перестанет подключаться к ней автоматически.')) {
                      await dev.forget();
                    }
                  },
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Забыть текущую гирлянду'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _manual(BuildContext context, DeviceService dev) async {
    final ctrl = TextEditingController(text: dev.currentIp ?? '192.168.');
    final ip = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('IP-адрес гирлянды'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: ctrl, keyboardType: TextInputType.number, autofocus: true),
          const SizedBox(height: 12),
          const Text('Адрес можно посмотреть в списке устройств роутера (имя treelight-…). '
              'Если телефон подключён к сети самой гирлянды - 192.168.4.1.'),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('Подключить')),
        ],
      ),
    );
    if (ip == null || ip.trim().isEmpty) return;
    final ok = await dev.connectManual(ip);
    if (!context.mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Не удалось подключиться к $ip')));
    } else if (asPage) {
      Navigator.pop(context);
    }
  }
}
