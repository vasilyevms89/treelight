import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/catalog.dart';
import '../protocol/protocol.dart';
import '../services/device_service.dart';
import 'calibration_page.dart';
import 'widgets/common.dart';
import 'widgets/tree_view.dart';

class MapPage extends StatefulWidget {
  const MapPage({super.key});
  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> {
  List<List<int>>? _map;
  bool _loading = false;

  Future<void> _load() async {
    setState(() => _loading = true);
    final m = await context.read<DeviceService>().readMap();
    if (mounted) {
      setState(() {
        _map = m;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dev = context.watch<DeviceService>();
    final mode = dev.state.mapMode;
    final on = dev.connected;
    final is3d = mode == MapMode.wall || mode == MapMode.room;
    final modeName = switch (mode) {
      MapMode.flat => 'Плоская карта (1 ракурс)',
      MapMode.wall => 'Ёлка у стены (3 ракурса, объём спереди)',
      MapMode.room => 'Ёлка в центре комнаты (полное 3D)',
      _ => 'Не откалибровано - используется типовая спираль',
    };
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Card(
          margin: const EdgeInsets.all(16),
          child: ListTile(
            leading: Icon(mode == MapMode.none ? Icons.help_outline : Icons.check_circle, color: mode == MapMode.none ? null : Colors.green),
            title: const Text('Карта светодиодов'),
            subtitle: Text(modeName),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FilledButton.icon(
            onPressed: on
                ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CalibrationPage())).then((_) {
                      if (_map != null) _load();
                    })
                : null,
            icon: const Icon(Icons.photo_camera),
            label: Text(mode == MapMode.none ? 'Откалибровать камерой' : 'Откалибровать заново'),
          ),
        ),
        const HelpCard(
          icon: Icons.info_outline,
          title: 'Зачем это нужно',
          lines: [
            'Гирлянда не знает, как она висит на ёлке. Камера телефона находит каждую лампочку, и эффекты рисуются по настоящей картинке: огонь поднимается снизу вверх, полосы идут ровно.',
            'Для ёлки в центре комнаты карта получается объёмной - цвета могут вращаться вокруг ствола.',
            'Занимает 2-5 минут. Нужна темнота и неподвижный телефон.',
          ],
        ),
        if (mode != MapMode.none) ...[
          const SectionTitle('Карта'),
          if (_map == null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: OutlinedButton.icon(
                onPressed: on && !_loading ? _load : null,
                icon: _loading ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.view_in_ar),
                label: const Text('Показать карту'),
              ),
            )
          else ...[
            TreeView(map: _map!, is3d: is3d),
            const Center(child: Text('Цвет точки - номер в цепочке (от красного к фиолетовому). Крутите пальцем.')),
          ],
          const SectionTitle('Проверка'),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text('По ёлке пробежит светлая полоса. Если направление неверное - откалибруйте заново.'),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton(onPressed: on ? () => dev.runTest(TestKind.leftRight) : null, child: const Text('Слева направо')),
              OutlinedButton(onPressed: on ? () => dev.runTest(TestKind.bottomTop) : null, child: const Text('Снизу вверх')),
              if (is3d) OutlinedButton(onPressed: on ? () => dev.runTest(TestKind.backFront) : null, child: const Text('Сзади вперёд')),
              if (is3d) OutlinedButton(onPressed: on ? () => dev.runTest(TestKind.clockwise) : null, child: const Text('Вокруг ствола')),
            ]),
          ),
        ],
        const SectionTitle('Режимы калибровки'),
        for (final m in calibModes)
          ListTile(
            leading: Icon(m.angles.length == 1 ? Icons.crop_portrait : (m.angles.length == 3 ? Icons.flip_to_front : Icons.threesixty)),
            title: Text(m.title),
            subtitle: Text(m.subtitle),
          ),
      ],
    );
  }
}
