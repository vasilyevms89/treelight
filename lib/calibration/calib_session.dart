// Съёмка одного ракурса: лампы зажигаются по одной, на каждом кадре
// ищется самое яркое место относительно тёмного кадра.
//
// 1. prepare(): вся гирлянда горит (фокус, экспозиция, фиксация), потом мигает 3 раза.
//    По миганию - контур ёлки (treeQuad) и задержка камеры: через сколько кадров после
//    подтверждения от гирлянды камера видит изменение.
// 2. Пользователь поправляет углы контура (или соглашается).
// 3. capture(): лампы по одной, поиск только внутри контура.
//    «Быстро»: кадр через задержку + 1 кадр; если на кадре ещё прежняя лампа (кадр старый) -
//    берём следующий; не нашлась за 330 мс - лампы не видно.
//    «Наглядно»: 0,5 с на лампу, глазом видно, что происходит.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';

import '../protocol/protocol.dart';
import '../services/device_service.dart';
import 'calib_math.dart';
import 'frame_source.dart';

class ViewResult {
  final Map<int, Spot> pts;
  final LumaFrame preview; // кадр "всё горит" - для показа найденных точек
  final List<Pt> quad; // контур ёлки (доли кадра)
  final int frames;
  final Duration time;
  const ViewResult(this.pts, this.preview, this.quad, this.frames, this.time);
  int get found => pts.length;
}

/// Итог подготовки: кадры, предложенный контур и задержка камеры.
class Prepared {
  final LumaFrame allOn, dark;
  final List<Pt> quad;
  final bool autoQuad; // контур найден по миганию (false - весь кадр)
  final int latency; // кадров от подтверждения гирлянды до кадра, где изменение видно
  const Prepared(this.allOn, this.dark, this.quad, this.autoQuad, this.latency);
}

const List<Pt> fullFrame = [Pt(0, 0), Pt(1, 0), Pt(1, 1), Pt(0, 1)];

class CalibCancelled implements Exception {}

class ViewCapture {
  final DeviceService dev;
  final FrameSource src;
  final int ledCount;
  final bool fast; // «Быстро» (только при видеопотоке) или «Наглядно»
  static const Duration visualPerLamp = Duration(milliseconds: 500);
  static const int fastTimeoutMs = 330;
  final ValueNotifier<double> progress = ValueNotifier(0);
  final ValueNotifier<String> status = ValueNotifier('');
  /// Найденные лампы (доли ширины/высоты кадра) - для точек поверх камеры.
  final ValueNotifier<List<Offset>> found = ValueNotifier(const []);
  /// Где нашлась текущая лампа (null - не видно).
  final ValueNotifier<Offset?> current = ValueNotifier(null);
  bool _cancel = false;
  int _frames = 0;
  final Stopwatch _sw = Stopwatch();

  ViewCapture(this.dev, this.src, this.ledCount, {bool fast = true}) : fast = fast && src.isStreaming;

  void cancel() => _cancel = true;
  bool get cancelled => _cancel;

  void _check() {
    if (_cancel) throw CalibCancelled();
  }

  Future<void> _cal(int mode, [int a = 0, int b = 0]) async {
    _check();
    if (!await dev.calShow(mode, a, b)) throw Exception('Гирлянда не отвечает. Проверьте, что телефон в той же сети.');
    _check();
  }

  Future<LumaFrame> _frame({int skip = 0}) async {
    final f = await src.next(skip: skip);
    _frames++;
    _check();
    return f;
  }

  void _sameSize(LumaFrame a, LumaFrame b) {
    if (a.w != b.w || a.h != b.h) throw Exception('Размер кадра изменился - не поворачивайте телефон');
  }

  /// Сколько точек кадра заметно светлее тёмного (по сетке через 3 пикселя).
  static int _litCount(LumaFrame dark, LumaFrame f) {
    var c = 0;
    for (var i = 0; i < f.data.length; i += 3) {
      if (f.data[i] - dark.data[i] > 40) c++;
    }
    return c;
  }

  /// Фокус, фиксация, мигание: контур ёлки и задержка камеры. Экспозиция остаётся
  /// зафиксированной до конца capture() или release().
  Future<Prepared> prepare() async {
    _sw.start();
    status.value = 'Навожу фокус на гирлянду…';
    await _cal(CalShow.all);
    await src.refocus();
    await Future.delayed(const Duration(milliseconds: 1500));
    _check();
    await _frame(skip: 3);
    await src.lockExposure(true);
    await _cal(CalShow.all);
    final allOn = await _frame(skip: 2);

    final blinks = <(Uint8List, Uint8List)>[];
    var latency = 0;
    LumaFrame? dark;
    for (var c = 0; c < 3; c++) {
      status.value = 'Мигаю гирляндой: ищу ёлку в кадре (${c + 1} из 3)…';
      progress.value = c / 3;
      await _cal(CalShow.off);
      final d = await _frame(skip: 3);
      _sameSize(d, allOn);
      await _cal(CalShow.all);
      // кадры подряд сразу после подтверждения: в каком из них ёлка уже горит
      final seq = <LumaFrame>[];
      for (var k = 0; k < (src.isStreaming ? 7 : 2); k++) {
        seq.add(await _frame());
      }
      final counts = [for (final f in seq) _litCount(d, f)];
      final top = counts.reduce(math.max);
      if (top > 20) {
        final k = counts.indexWhere((v) => v >= top * 0.6) + 1;
        latency = math.max(latency, k);
      }
      _sameSize(seq.last, allOn);
      blinks.add((d.data, seq.last.data));
      dark = d;
    }
    if (latency == 0) latency = 3;
    final q = treeQuad(blinks, allOn.w, allOn.h);
    progress.value = 1;
    // пока пользователь смотрит на контур - ёлка горит
    await _cal(CalShow.all);
    return Prepared(allOn, dark!, q ?? fullFrame, q != null, latency);
  }

  /// Лампы по одной, поиск внутри [quad].
  Future<ViewResult> capture(Prepared p, List<Pt> quad) async {
    _sw.start();
    progress.value = 0;
    found.value = const [];
    try {
      await _cal(CalShow.off);
      final dark = await _frame(skip: math.max(2, p.latency + 1));
      _sameSize(dark, p.allOn);
      final w = dark.w, h = dark.h;
      final full = identical(quad, fullFrame);
      final mask = full ? null : quadMask(quad, w, h);
      final staleR = math.max(3.0, w * 0.01);

      final pts = <int, Spot>{};
      final peaks = <double>[];
      var minPeak = singleMinPeak;
      Spot? prev;
      for (var i = 0; i < ledCount; i++) {
        status.value = 'Лампа ${i + 1} из $ledCount · найдено ${pts.length}';
        progress.value = i / ledCount;
        final t0 = _sw.elapsedMilliseconds;
        await _cal(CalShow.single, i & 0xFF, i >> 8);
        Spot? s;
        if (fast) {
          // кадр через задержку камеры + 1; пока на кадре прежняя лампа - он старый, ждём следующий
          var f = await _frame(skip: p.latency);
          Spot? stale;
          var staleN = 0;
          while (true) {
            _sameSize(f, dark);
            final c = findSingle(dark.data, f.data, w, h, minPeak, mask: mask);
            if (c != null) {
              final pv = prev;
              final near = pv != null && math.sqrt((c.x - pv.x) * (c.x - pv.x) + (c.y - pv.y) * (c.y - pv.y)) < staleR;
              if (!near) {
                s = c;
                break;
              }
              stale = c;
              staleN++;
            }
            if (_sw.elapsedMilliseconds - t0 >= fastTimeoutMs) break;
            f = await _frame();
          }
          // лампа и правда рядом с предыдущей (провод свёрнут): стоит на месте несколько кадров
          if (s == null && stale != null && staleN >= 3) s = stale;
        } else {
          // половина времени - камере на то, чтобы точно увидеть новую лампу
          final settle = visualPerLamp.inMilliseconds ~/ 2 - (_sw.elapsedMilliseconds - t0);
          if (settle > 0) await Future.delayed(Duration(milliseconds: settle));
          final f = await _frame(skip: 2);
          _sameSize(f, dark);
          s = findSingle(dark.data, f.data, w, h, minPeak, mask: mask);
        }
        prev = s;
        current.value = s == null ? null : Offset(s.x / w, s.y / h);
        if (s != null) {
          found.value = [...found.value, Offset(s.x / w, s.y / h)];
          pts[i] = s;
          peaks.add(s.w);
          // порог подстраивается под типичную яркость ламп: отсекает блики и шум
          if (peaks.length >= 10 && peaks.length % 10 == 0) {
            final sorted = List.of(peaks)..sort();
            final mp = (sorted[sorted.length ~/ 2] * 0.3).round();
            minPeak = mp > singleMinPeak ? mp : singleMinPeak;
          }
        }
        if (!fast) {
          // остаток времени - пауза, чтобы было видно глазом
          final rest = visualPerLamp.inMilliseconds - (_sw.elapsedMilliseconds - t0);
          if (rest > 0) await Future.delayed(Duration(milliseconds: rest));
        }
      }
      current.value = null;
      final clean = removeChainOutliers(pts, ledCount);
      progress.value = 1;
      status.value = 'Готово';
      return ViewResult(clean, p.allOn, quad, _frames, _sw.elapsed);
    } finally {
      await release();
    }
  }

  /// Снять фиксацию камеры и погасить гирлянду (после съёмки или отмены).
  Future<void> release() async {
    await src.lockExposure(false);
    if (!_cancel) await dev.calShow(CalShow.off);
  }
}
