import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Карта светодиодов: точки в 3D, вращаются пальцем (или сами, пока не трогают).
/// Координаты 0..255: x слева направо, y снизу вверх, z к зрителю.
class TreeView extends StatefulWidget {
  final List<List<int>> map;
  final bool is3d;
  final Set<int> highlight; // например, не найденные - другим цветом
  final double height;
  const TreeView({super.key, required this.map, this.is3d = true, this.highlight = const {}, this.height = 320});

  @override
  State<TreeView> createState() => _TreeViewState();
}

class _TreeViewState extends State<TreeView> with SingleTickerProviderStateMixin {
  double _yaw = 0;
  bool _touched = false;
  late final AnimationController _anim;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(vsync: this, duration: const Duration(seconds: 12))
      ..addListener(() {
        if (!_touched && widget.is3d) setState(() => _yaw = _anim.value * 2 * math.pi);
      })
      ..repeat();
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onHorizontalDragStart: (_) => _touched = true,
      onHorizontalDragUpdate: (d) => setState(() => _yaw += d.delta.dx / 80),
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: CustomPaint(
          painter: _TreePainter(widget.map, widget.is3d ? _yaw : 0, widget.highlight, Theme.of(context).colorScheme),
        ),
      ),
    );
  }
}

class _TreePainter extends CustomPainter {
  final List<List<int>> map;
  final double yaw;
  final Set<int> hl;
  final ColorScheme cs;
  _TreePainter(this.map, this.yaw, this.hl, this.cs);

  @override
  void paint(Canvas canvas, Size size) {
    if (map.isEmpty) return;
    final c = math.cos(yaw), s = math.sin(yaw);
    final pts = <(double, double, double, int)>[];
    for (var i = 0; i < map.length; i++) {
      final x = map[i][0] - 128.0, y = map[i][1] - 128.0, z = map[i][2] - 128.0;
      final rx = x * c - z * s;
      final rz = x * s + z * c;
      pts.add((rx, y, rz, i));
    }
    pts.sort((a, b) => a.$3.compareTo(b.$3)); // дальние первыми
    final scale = math.min(size.width, size.height) / 280;
    final cx = size.width / 2, cy = size.height / 2;
    // линия цепочки - тонко, чтобы был виден порядок
    final line = Paint()
      ..color = cs.outlineVariant.withValues(alpha: 0.35)
      ..strokeWidth = 1;
    Offset proj(int i) {
      final x = map[i][0] - 128.0, y = map[i][1] - 128.0, z = map[i][2] - 128.0;
      return Offset(cx + (x * c - z * s) * scale, cy - y * scale);
    }

    for (var i = 1; i < map.length; i++) {
      canvas.drawLine(proj(i - 1), proj(i), line);
    }
    for (final p in pts) {
      final depth = (p.$3 + 128) / 256; // 0 - дальше, 1 - ближе
      final hue = 360.0 * p.$4 / map.length; // цвет по номеру: видно направление цепочки
      final color = hl.contains(p.$4)
          ? Colors.redAccent
          : HSVColor.fromAHSV(1, hue, 0.8, 0.5 + 0.5 * depth).toColor();
      canvas.drawCircle(Offset(cx + p.$1 * scale, cy - p.$2 * scale), 2.0 + 2.0 * depth, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_TreePainter old) => old.yaw != yaw || old.map != map || old.hl != hl;
}

/// Схема сверху: ёлка и положения камеры для ракурсов.
class TopViewDiagram extends StatelessWidget {
  final List<double> angles; // градусы, 0 - спереди (внизу схемы)
  final int current;
  const TopViewDiagram({super.key, required this.angles, required this.current});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 150,
        width: 150,
        child: CustomPaint(painter: _TopPainter(angles, current, Theme.of(context).colorScheme)),
      );
}

class _TopPainter extends CustomPainter {
  final List<double> angles;
  final int current;
  final ColorScheme cs;
  _TopPainter(this.angles, this.current, this.cs);

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width * 0.38;
    canvas.drawCircle(c, size.width * 0.16, Paint()..color = const Color(0xFF2E7D32));
    canvas.drawCircle(c, r, Paint()
      ..color = cs.outlineVariant
      ..style = PaintingStyle.stroke);
    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (var k = 0; k < angles.length; k++) {
      final a = angles[k] * math.pi / 180;
      // азимут 0 - зритель внизу схемы; +90 - справа от ёлки (вид сверху: X вправо, Z вниз)
      final p = c + Offset(math.sin(a) * r, math.cos(a) * r);
      final done = k < current;
      final now = k == current;
      canvas.drawCircle(p, now ? 12 : 9, Paint()..color = now ? cs.primary : (done ? cs.tertiary : cs.surfaceContainerHighest));
      tp.text = TextSpan(text: '${k + 1}', style: TextStyle(color: now ? cs.onPrimary : cs.onSurface, fontSize: 11, fontWeight: FontWeight.bold));
      tp.layout();
      tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
      if (now) {
        // стрелка взгляда - на ёлку
        canvas.drawLine(p, c + (p - c) * 0.5, Paint()
          ..color = cs.primary
          ..strokeWidth = 2);
      }
    }
  }

  @override
  bool shouldRepaint(_TopPainter old) => old.current != current;
}
