// Математика калибровки TreeLight - простой и надёжный вариант.
// Эталон на Python: tools/calibration_sim/calib_simple.py
//
// 1. Съёмка: лампы зажигаются по одной, на каждом кадре ищется самое яркое
//    место относительно тёмного кадра (findSingle).
// 2. Плоская карта (1 ракурс): x, y прямо со снимка.
// 3. Объём (3-4 ракурса): высота - со снимка; угол вокруг ствола - по сдвигу
//    лампы от оси ёлки на снимке: угол = азимут ракурса + asin(сдвиг / полуширина
//    ёлки на этой высоте); по нескольким ракурсам углы усредняются; расстояние
//    от ствола - по форме ёлки (конус). Без итераций, считается мгновенно.
// 4. Контур ёлки (treeQuad): вся гирлянда мигает, по разнице кадров строится
//    трапеция с запасом; лампы ищутся только внутри неё - блики на полу и стенах не мешают.
// 5. Проверка цепочки (chainOutliers): соседние лампы на проводе физически рядом -
//    точка, которая не согласуется с соседями, выбрасывается и достраивается по ним.

import 'dart:math' as math;
import 'dart:typed_data';

const int singleMinPeak = 30; // минимальная яркость лампы над тёмным кадром
const int centroidRadius = 4; // радиус уточнения центра пятна, пиксели

/// Найденная лампа на снимке: координаты (пиксели) и яркость пика.
class Spot {
  final double x, y, w;
  const Spot(this.x, this.y, this.w);
}

/// Одна горящая лампа: центр яркого пятна относительно тёмного кадра.
/// null - лампы не видно (за веткой, за ёлкой).
/// [mask] - где искать (1 - внутри контура ёлки), null - по всему кадру.
Spot? findSingle(Uint8List dark, Uint8List frame, int w, int h, int minPeak, {Uint8List? mask}) {
  var best = -1, bestV = -1 << 30;
  for (var i = 0; i < w * h; i++) {
    if (mask != null && mask[i] == 0) continue;
    final v = frame[i] - dark[i];
    if (v > bestV) {
      bestV = v;
      best = i;
    }
  }
  if (bestV < minPeak) return null;
  final bx = best % w, by = best ~/ w;
  final thr = bestV ~/ 3;
  double sx = 0, sy = 0, sw = 0;
  const r = centroidRadius;
  for (var y = math.max(0, by - r); y < math.min(h, by + r + 1); y++) {
    for (var x = math.max(0, bx - r); x < math.min(w, bx + r + 1); x++) {
      final v = frame[y * w + x] - dark[y * w + x];
      if (v >= thr) {
        sx += x * v;
        sy += y * v;
        sw += v;
      }
    }
  }
  return sw > 0 ? Spot(sx / sw, sy / sw, bestV.toDouble()) : null;
}

/// Точка в долях кадра (0..1).
class Pt {
  final double x, y;
  const Pt(this.x, this.y);
}

/// Контур ёлки по миганию всей гирлянды: [blinks] - пары (тёмный кадр, кадр "всё горит").
/// Пиксели, которые светлеют при КАЖДОМ включении и достаточно ярко (порог 0.45 от самых
/// ярких), - это лампы; тусклые отсветы на полу и стенах в порог не проходят.
/// Результат - трапеция с запасом 4%: левый-верх, правый-верх, правый-низ, левый-низ.
/// null - ёлку не разглядеть (тогда ищем по всему кадру).
List<Pt>? treeQuad(List<(Uint8List, Uint8List)> blinks, int w, int h) {
  if (blinks.isEmpty) return null;
  final n = w * h;
  final m = Uint8List(n)..fillRange(0, n, 255);
  for (final (dark, on) in blinks) {
    for (var i = 0; i < n; i++) {
      final v = on[i] - dark[i];
      final c = v < 0 ? 0 : v;
      if (c < m[i]) m[i] = c;
    }
  }
  final hist = List<int>.filled(256, 0);
  for (var i = 0; i < n; i++) {
    hist[m[i]]++;
  }
  var acc = 0, p995 = 255;
  for (var v = 255; v >= 0; v--) {
    acc += hist[v];
    if (acc >= n * 0.005) {
      p995 = v;
      break;
    }
  }
  final thr = math.max(25, (p995 * 0.45).round());
  final xs = <double>[], ys = <double>[];
  for (var i = 0; i < n; i++) {
    if (m[i] >= thr) {
      xs.add((i % w).toDouble());
      ys.add((i ~/ w).toDouble());
    }
  }
  if (xs.length < 30) return null;
  final top = _pct(ys, 0.01), bot = _pct(ys, 0.99);
  final band = math.max((bot - top) * 0.15, 2.0);
  (double, double) span(bool upper) {
    final b = <double>[
      for (var j = 0; j < xs.length; j++)
        if (upper ? ys[j] <= top + band : ys[j] >= bot - band) xs[j]
    ];
    if (b.length < 3) return (_pct(xs, 0.03), _pct(xs, 0.97));
    return (_pct(b, 0.03), _pct(b, 0.97));
  }

  var (tl, tr) = span(true);
  final (bl, br) = span(false);
  // верх не уже 15% низа - иначе один огонёк на макушке даёт слишком острый угол
  final minTop = (br - bl) * 0.15;
  if (tr - tl < minTop) {
    final c = (tl + tr) / 2;
    tl = c - minTop / 2;
    tr = c + minTop / 2;
  }
  final mx = 0.04 * w, my = 0.04 * h;
  double nx(double v) => (v / w).clamp(0.0, 1.0);
  double ny(double v) => (v / h).clamp(0.0, 1.0);
  return [
    Pt(nx(tl - mx), ny(top - my)),
    Pt(nx(tr + mx), ny(top - my)),
    Pt(nx(br + mx), ny(bot + my)),
    Pt(nx(bl - mx), ny(bot + my)),
  ];
}

/// Маска кадра: 1 - внутри многоугольника [q] (доли кадра), 0 - снаружи.
Uint8List quadMask(List<Pt> q, int w, int h) {
  final out = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final py = (y + 0.5) / h;
    final xs = <double>[];
    for (var k = 0; k < q.length; k++) {
      final a = q[k], b = q[(k + 1) % q.length];
      if ((a.y <= py) != (b.y <= py)) xs.add(a.x + (py - a.y) / (b.y - a.y) * (b.x - a.x));
    }
    xs.sort();
    for (var j = 0; j + 1 < xs.length; j += 2) {
      final x0 = math.max(0, (xs[j] * w - 0.5).ceil()), x1 = math.min(w - 1, (xs[j + 1] * w - 0.5).floor());
      for (var x = x0; x <= x1; x++) {
        out[y * w + x] = 1;
      }
    }
  }
  return out;
}

double _dist(List<double> a, List<double> b) {
  double s = 0;
  for (var k = 0; k < a.length; k++) {
    s += (a[k] - b[k]) * (a[k] - b[k]);
  }
  return math.sqrt(s);
}

/// Проверка цепочки. Между лампами i и k провод не длиннее |i-k| шагов, значит и
/// расстояние между ними не больше lim*|i-k|, где lim = [factor] x типичный шаг.
/// Каждую точку сверяем с двумя ближайшими найденными с каждой стороны; не согласна
/// с большинством - убираем. Повторяем, пока что-то убирается.
/// Если набралось больше [maxPart] точек - данные шумные, ничего не трогаем.
/// Возвращает номера оставшихся точек.
Set<int> chainOutliers(Map<int, List<double>> pts, {double factor = 2.5, double minLim = 2, double maxPart = 1}) {
  final keys = pts.keys.toList()..sort();
  final gaps = <double>[
    for (final i in keys)
      if (pts.containsKey(i + 1)) _dist(pts[i]!, pts[i + 1]!)
  ];
  if (gaps.length < 5) return keys.toSet();
  final lim = math.max(_pct(gaps, 0.5) * factor, minLim);
  final idx = List.of(keys);
  for (var pass = 0; pass < 20; pass++) {
    final rm = <int>{};
    for (var j = 0; j < idx.length; j++) {
      final i = idx[j];
      var bad = 0, cnt = 0;
      for (var t = math.max(0, j - 2); t < math.min(idx.length, j + 3); t++) {
        if (t == j) continue;
        final k = idx[t];
        cnt++;
        if (_dist(pts[i]!, pts[k]!) > lim * (k - i).abs()) bad++;
      }
      if (bad * 2 > cnt) rm.add(i);
    }
    if (rm.isEmpty) break;
    idx.removeWhere(rm.contains);
  }
  if (keys.length - idx.length > maxPart * keys.length) return keys.toSet();
  return idx.toSet();
}

/// Убрать с одного снимка точки, выпадающие из цепочки (блики, отражения).
Map<int, Spot> removeChainOutliers(Map<int, Spot> pts, int ledCount, {double factor = 2.5}) {
  final keep = chainOutliers({for (final e in pts.entries) e.key: [e.value.x, e.value.y]}, factor: factor);
  return {for (final e in pts.entries) if (keep.contains(e.key)) e.key: e.value};
}

/// Результат одного ракурса.
class ViewData {
  final double angle; // азимут камеры, градусы (0 - спереди, +90 - справа от ёлки)
  final Map<int, Spot> pts;
  final int w, h;
  const ViewData(this.angle, this.pts, this.w, this.h);
}

double _pct(List<double> v, double p) {
  final s = List.of(v)..sort();
  return s[math.min(s.length - 1, (p * (s.length - 1) + 0.5).floor())];
}

/// Геометрия ёлки на одном снимке: ось, низ, высота и полуширина hw(h) = a + b*h.
class _ViewGeo {
  final double cx, yBottom, span, a, b, base;
  _ViewGeo(this.cx, this.yBottom, this.span, this.a, this.b, this.base);

  factory _ViewGeo.of(ViewData v) {
    final xs = [for (final s in v.pts.values) s.x];
    final ys = [for (final s in v.pts.values) s.y];
    final cx = _pct(xs, 0.5);
    final yb = _pct(ys, 0.98), yt = _pct(ys, 0.02); // y на снимке растёт вниз
    final span = math.max(yb - yt, 1.0);
    const bins = 8;
    final hs = <double>[], hws = <double>[];
    for (var k = 0; k < bins; k++) {
      final lo = k / bins, hi = (k + 1) / bins;
      final d = <double>[
        for (var j = 0; j < xs.length; j++)
          if ((yb - ys[j]) / span >= lo && (yb - ys[j]) / span < hi) (xs[j] - cx).abs()
      ];
      if (d.length >= 3) {
        hs.add((lo + hi) / 2);
        hws.add(_pct(d, 0.9));
      }
    }
    double a, b;
    if (hs.length >= 2) {
      final m = hs.length.toDouble();
      double sx = 0, sy = 0, sxx = 0, sxy = 0;
      for (var j = 0; j < hs.length; j++) {
        sx += hs[j];
        sy += hws[j];
        sxx += hs[j] * hs[j];
        sxy += hs[j] * hws[j];
      }
      final den = m * sxx - sx * sx;
      b = den.abs() > 1e-12 ? (m * sxy - sx * sy) / den : 0.0;
      a = (sy - b * sx) / m;
    } else {
      a = math.max(_pct([for (final x in xs) (x - cx).abs()], 0.9), 1.0);
      b = 0;
    }
    final base = math.max(math.max(a, a + b), 1.0);
    return _ViewGeo(cx, yb, span, a, b, base);
  }
}

double _wrap(double a) => math.atan2(math.sin(a), math.cos(a));

double _circMean(Iterable<double> v) {
  double sx = 0, cy = 0;
  for (final a in v) {
    sx += math.sin(a);
    cy += math.cos(a);
  }
  return math.atan2(sx, cy);
}

/// Тусклые точки на каждом снимке: вдвое темнее соседей по цепочке (±4 лампы) -
/// похоже, лампу видно сквозь ветки.
List<Set<int>> _dimSpots(List<ViewData> views) => [
      for (final v in views)
        {
          for (final e in v.pts.entries)
            if (() {
              final nb = <double>[
                for (var j = e.key - 4; j <= e.key + 4; j++)
                  if (j != e.key && v.pts[j] != null) v.pts[j]!.w
              ]..sort();
              return nb.length >= 2 && e.value.w < 0.5 * nb[nb.length ~/ 2];
            }())
              e.key
        }
    ];

/// Угол каждой лампы с учётом того, что её могли увидеть сквозь ветки с обратной стороны.
/// По одному снимку лампа спереди со сдвигом s и лампа сзади с тем же сдвигом неотличимы:
/// угол = азимут + asin(s) или азимут + 180° - asin(s). Выбираем вариант, который лучше сходится:
/// с другими ракурсами; с тем, где лампы НЕ видно (смотрит на камеру, а не нашлась - вряд ли
/// она там); с соседями по цепочке; с яркостью (сквозь ветки лампа тусклее соседей).
/// Эталон и подбор весов - tools/calibration_sim/calib_simple.py (front_back).
Map<int, double> _frontBack(List<Map<int, (double, double, double)>> obs, List<double> az, List<Set<int>> dim) {
  const back = 0.6, backDim = 0.1, frontDim = 0.3, hidden = 0.5, neigh = 0.7, margin = 0.1;
  final facing = math.cos(55 * math.pi / 180);
  final cand = <int, List<(int, double, double)>>{};
  for (var k = 0; k < obs.length; k++) {
    obs[k].forEach((i, o) {
      final a = math.asin(o.$2.clamp(-1.0, 1.0));
      (cand[i] ??= []).add((k, az[k] + a, az[k] + math.pi - a));
    });
  }
  double cost(int i, double th, double? pred) {
    double c = 0;
    final seen = <int>{};
    for (final (k, f, b) in cand[i]!) {
      seen.add(k);
      final d = dim[k].contains(i);
      c += math.min(_wrap(th - f).abs() + (d ? frontDim : 0), _wrap(th - b).abs() + (d ? backDim : back));
    }
    for (var k = 0; k < az.length; k++) {
      if (!seen.contains(k) && math.cos(th - az[k]) > facing) c += hidden;
    }
    if (pred != null) c += neigh * _wrap(th - pred).abs();
    return c;
  }

  var theta = {for (final e in cand.entries) e.key: _circMean([for (final c in e.value) c.$2])};
  for (var it = 0; it < 3; it++) {
    final next = <int, double>{};
    cand.forEach((i, cs) {
      final nb = [for (final j in [i - 2, i - 1, i + 1, i + 2]) if (theta[j] != null) theta[j]!];
      final pred = nb.isEmpty ? null : _circMean(nb);
      final front = _circMean([for (final c in cs) c.$2]);
      var best = front;
      var bestC = double.infinity;
      for (final c in cs) {
        for (final th in [c.$2, c.$3]) {
          final v = cost(i, th, pred);
          if (v < bestC) {
            bestC = v;
            best = th;
          }
        }
      }
      // «сзади» - только если это заметно лучше, чем «всё спереди»
      if (bestC > cost(i, front, pred) - margin) best = front;
      next[i] = _circMean([for (final (_, f, b) in cs) _wrap(best - f).abs() <= _wrap(best - b).abs() ? f : b]);
    });
    theta = next;
  }
  return theta;
}

/// Готовая карта.
class MapResult {
  final List<List<int>> map; // [n][x, y, z] 0..255: x слева направо, y снизу вверх, z к зрителю
  final int missing; // не найдены ни на одном снимке (достроены по соседям)
  final bool flipped; // обходили ёлку в другую сторону - учтено
  final double aspect; // полуширина основания / высота ёлки (для спирали в прошивке)
  final int rejected; // выброшено проверкой цепочки в объёме
  const MapResult(this.map, this.missing, this.flipped, [this.aspect = 1 / 3, this.rejected = 0]);
}

/// Собрать карту из ракурсов. 1 ракурс - плоская карта, больше - объёмная.
MapResult buildMap(List<ViewData> views, int n) {
  final is3d = views.length > 1;
  final usable = [for (final v in views) if (v.pts.length >= 3) v];
  if (usable.isEmpty) return MapResult(List.generate(n, (_) => [128, 128, 128]), n, false);
  if (n <= 0) return const MapResult([], 0, false);
  final geo = [for (final v in usable) _ViewGeo.of(v)];

  // для каждой лампы в каждом ракурсе: высота 0..1, сдвиг от оси в полуширинах, радиус 0..1
  final obs = [for (var k = 0; k < usable.length; k++) <int, (double, double, double)>{}];
  for (var k = 0; k < usable.length; k++) {
    final g = geo[k];
    usable[k].pts.forEach((i, s) {
      final h = (g.yBottom - s.y) / g.span;
      final hw = math.max(g.a + g.b * math.min(math.max(h, 0.0), 1.0), 0.05 * g.base);
      obs[k][i] = (h, (s.x - g.cx) / hw, hw / g.base);
    });
  }

  // угол каждой лампы и разброс оценок между ракурсами
  (Map<int, double>, double) angles(int direction) {
    final res = <int, double>{};
    double spread = 0;
    var cnt = 0;
    for (var i = 0; i < n; i++) {
      final vals = <double>[];
      for (var k = 0; k < usable.length; k++) {
        final o = obs[k][i];
        if (o == null) continue;
        vals.add(direction * usable[k].angle * math.pi / 180 + math.asin(o.$2.clamp(-1.0, 1.0)));
      }
      if (vals.isEmpty) continue;
      double sx = 0, cy = 0;
      for (final a in vals) {
        sx += math.sin(a);
        cy += math.cos(a);
      }
      final mean = math.atan2(sx, cy);
      res[i] = mean;
      if (vals.length > 1) {
        for (final a in vals) {
          spread += math.atan2(math.sin(a - mean), math.cos(a - mean)).abs();
          cnt++;
        }
      }
    }
    return (res, spread / math.max(cnt, 1));
  }

  final p = List<List<double>?>.filled(n, null);
  var flipped = false;
  if (is3d) {
    // направление обхода - то, при котором ракурсы согласуются друг с другом
    var (ang, sp) = angles(1);
    final (ang2, sp2) = angles(-1);
    if (sp2 < sp) {
      ang = ang2;
      flipped = true;
    }
    // спереди или сквозь ветки сзади
    ang = _frontBack(obs, [for (final v in usable) (flipped ? -1 : 1) * v.angle * math.pi / 180], _dimSpots(usable));
    ang.forEach((i, th) {
      double hs = 0, rs = 0;
      var m = 0;
      for (var k = 0; k < usable.length; k++) {
        final o = obs[k][i];
        if (o == null) continue;
        hs += o.$1;
        rs += o.$3;
        m++;
      }
      final r = rs / m;
      p[i] = [r * math.sin(th), hs / m, r * math.cos(th)];
    });
  } else {
    obs[0].forEach((i, o) => p[i] = [o.$2 * o.$3, o.$1, 0.0]);
  }

  // пропорции ёлки (медиана по ракурсам)
  final asp = [for (final g in geo) g.base / g.span]..sort();
  final aspect = asp[asp.length ~/ 2];
  // проверка цепочки по готовым точкам: высоту переводим в единицы радиуса основания,
  // чтобы расстояния были настоящими. В объёме ошибки больше - порог мягче; если
  // выбрасывается больше 15% - не трогаем (иначе испортим карту целиком).
  final have = {for (var i = 0; i < n; i++) if (p[i] != null) i: [p[i]![0], p[i]![1] / math.max(aspect, 0.05), p[i]![2]]};
  final keep = chainOutliers(have, factor: is3d ? 3 : 2.5, minLim: 0.02, maxPart: is3d ? 0.15 : 0.5);
  var rejected = 0;
  for (var i = 0; i < n; i++) {
    if (p[i] != null && !keep.contains(i)) {
      p[i] = null;
      rejected++;
    }
  }

  // пропуски - по соседям цепочки
  final known = [for (var i = 0; i < n; i++) if (p[i] != null) i];
  if (known.isEmpty) return MapResult(List.generate(n, (_) => [128, 128, 128]), n, flipped, aspect, rejected);
  final q = <List<double>>[];
  for (var i = 0; i < n; i++) {
    if (p[i] != null) {
      q.add(p[i]!);
      continue;
    }
    int? prev, next;
    for (final k in known) {
      if (k < i) prev = k;
      if (k > i) {
        next = k;
        break;
      }
    }
    if (prev == null) {
      q.add(p[next!]!);
    } else if (next == null) {
      q.add(p[prev]!);
    } else {
      final t = (i - prev) / (next - prev);
      q.add([for (var c = 0; c < 3; c++) p[prev]![c] * (1 - t) + p[next]![c] * t]);
    }
  }
  int b(double v) => v.round().clamp(0, 255);
  final map = [
    for (final v in q) [b(128 + v[0] * 127), b(v[1] * 255), is3d ? b(128 + v[2] * 127) : 128]
  ];
  return MapResult(map, n - known.length, flipped, aspect, rejected);
}

/// Отразить слева направо (камера зеркалит / ответ "полоса бежит справа налево").
List<List<int>> mirrorX(List<List<int>> map) => [for (final v in map) [255 - v[0], v[1], v[2]]];

/// Перевернуть сверху вниз (ответ "полоса идёт сверху вниз").
List<List<int>> flipY(List<List<int>> map) => [for (final v in map) [v[0], 255 - v[1], v[2]]];
