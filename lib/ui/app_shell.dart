import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/device_service.dart';
import 'connect_page.dart';
import 'effects_page.dart';
import 'firmware_page.dart';
import 'home_page.dart';
import 'map_page.dart';
import 'settings_page.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final dev = context.watch<DeviceService>();
    // ещё ни разу не подключились - экран поиска с подсказками
    if (!dev.everConnected) return const ConnectPage();

    const pages = [HomePage(), EffectsPage(), MapPage(), SettingsPage()];
    return Scaffold(
      appBar: AppBar(
        title: Text(dev.deviceTitle),
        actions: [
          IconButton(
            tooltip: 'Другая гирлянда',
            icon: const Icon(Icons.swap_horiz),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ConnectPage(asPage: true))),
          ),
        ],
        bottom: dev.connected ? null : const PreferredSize(preferredSize: Size.fromHeight(36), child: _LinkBanner()),
      ),
      body: dev.protoMismatch ? const _Incompatible() : pages[_tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.lightbulb_outline), selectedIcon: Icon(Icons.lightbulb), label: 'Гирлянда'),
          NavigationDestination(icon: Icon(Icons.auto_awesome_outlined), selectedIcon: Icon(Icons.auto_awesome), label: 'Эффекты'),
          NavigationDestination(icon: Icon(Icons.view_in_ar_outlined), selectedIcon: Icon(Icons.view_in_ar), label: 'Карта'),
          NavigationDestination(icon: Icon(Icons.tune), label: 'Настройки'),
        ],
      ),
    );
  }
}

/// Прошивка говорит на другой версии протокола: управлять нельзя, только обновиться.
class _Incompatible extends StatelessWidget {
  const _Incompatible();
  @override
  Widget build(BuildContext context) {
    final dev = context.watch<DeviceService>();
    final fwProto = dev.info?.proto ?? 0;
    final fwOlder = fwProto < DeviceService.appProto;
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Icon(Icons.sync_problem, size: 72, color: Colors.orange),
      const SizedBox(height: 12),
      Text('Прошивка и приложение не совместимы', style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
      const SizedBox(height: 12),
      Text(
        'Прошивка ${dev.info?.version ?? '?'} (протокол $fwProto), приложение понимает протокол ${DeviceService.appProto}. '
        '${fwOlder ? 'Обновите прошивку гирлянды.' : 'Обновите приложение.'} '
        'Пока версии не совпадут, управление выключено, чтобы не испортить настройки гирлянды.',
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 24),
      FilledButton.icon(
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const FirmwarePage())),
        icon: const Icon(Icons.system_update_alt),
        label: const Text('Обновить прошивку'),
      ),
    ]);
  }
}

class _LinkBanner extends StatelessWidget {
  const _LinkBanner();
  @override
  Widget build(BuildContext context) {
    final dev = context.watch<DeviceService>();
    final cs = Theme.of(context).colorScheme;
    final text = dev.rebooting
        ? 'Гирлянда перезагружается…'
        : dev.connecting
            ? 'Подключаюсь…'
            : dev.searching
                ? 'Ищу гирлянду…'
                : 'Нет связи с гирляндой - пробую снова';
    return Container(
      height: 36,
      color: dev.rebooting ? cs.tertiaryContainer : cs.errorContainer,
      alignment: Alignment.center,
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
        const SizedBox(width: 10),
        Text(text),
      ]),
    );
  }
}
