// Тесты калибровки на синтетической ёлке (как tools/calibration_sim/check.py).
// Запуск: flutter test

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:treelight/calibration/calib_math.dart';

const int W = 360, H = 480;
const double fov = 60 * math.pi / 180;

double _gauss(math.Random r) {
  final u1 = math.max(r.nextDouble(), 1e-12), u2 = r.nextDouble();
  return math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2);
}

/// Гирлянда спиралью по конусу (высота 1.8 м, радиус 0.6 м); лампы на проводе
/// через равные расстояния, как у настоящей гирлянды.
List<List<double>> makeTree(int n, math.Random rng) {
  const height = 1.8, radius = 0.6, turns = 9.0;
  final dense = <List<double>>[];
  for (var j = 0; j <= 4000; j++) {
    final t = j / 4000;
    final y = 0.1 + t * height * 0.92;
    final r = radius * (1 - y / height);
    final a = math.sqrt(t) * turns * 2 * math.pi; // внизу витки шире
    dense.add([r * math.sin(a), y, r * math.cos(a)]);
  }
  final len = <double>[0];
  for (var j = 1; j < dense.length; j++) {
    final p = dense[j], q = dense[j - 1];
    len.add(len.last + math.sqrt((p[0] - q[0]) * (p[0] - q[0]) + (p[1] - q[1]) * (p[1] - q[1]) + (p[2] - q[2]) * (p[2] - q[2])));
  }
  final out = <List<double>>[];
  var k = 0;
  for (var i = 0; i < n; i++) {
    final s = len.last * i / (n - 1);
    while (k < len.length - 2 && len[k + 1] < s) {
      k++;
    }
    final jit = 0.8 + 0.2 * rng.nextDouble();
    out.add([dense[k][0] * jit, dense[k][1], dense[k][2] * jit]);
  }
  return out;
}

/// Снимок с азимута azDeg: лампы, обращённые к камере (и не за веткой).
/// [back] - доля задних ламп, которые видно сквозь ветки (они тусклее: яркость 40 против 100).
ViewData shoot(List<List<double>> tree, double azDeg, double nominal, math.Random rng, {bool mirror = false, double back = 0}) {
  final az = azDeg * math.pi / 180;
  const dist = 2.6, camH = 0.95;
  final f = (W / 2) / math.tan(fov / 2);
  final pts = <int, Spot>{};
  for (var i = 0; i < tree.length; i++) {
    final p = tree[i];
    final facing = p[0] * math.sin(az) + p[2] * math.cos(az);
    final r = math.sqrt(p[0] * p[0] + p[2] * p[2]);
    var w = 100.0;
    if (facing < -0.1 * r) {
      if (back <= 0 || rng.nextDouble() >= back) continue;
      w = 40; // сквозь ветки
    } else if (rng.nextDouble() < 0.08) {
      continue;
    }
    final zc = dist - facing;
    var x = W / 2 + f * (p[0] * math.cos(az) - p[2] * math.sin(az)) / zc;
    final y = H / 2 - f * (p[1] - camH) / zc + 20;
    if (mirror) x = W - 1 - x;
    pts[i] = Spot(x + 0.5 * _gauss(rng), y + 0.5 * _gauss(rng), w);
  }
  return ViewData(nominal, pts, W, H);
}

/// Медианная ошибка угла вокруг ствола (градусы) по найденным лампам.
/// Зеркало по X исправляет пользователь в проверке «слева направо» - берём лучшее из двух.
double angleError(MapResult r, List<List<double>> tree, List<ViewData> views) {
  final seen = [for (var i = 0; i < tree.length; i++) if (views.any((v) => v.pts.containsKey(i))) i];
  double best = 1e9;
  for (final s in [1, -1]) {
    final e = <double>[];
    for (final i in seen) {
      final tt = math.atan2(tree[i][0], tree[i][2]);
      final tg = math.atan2(s * (r.map[i][0] - 128.0), r.map[i][2] - 128.0);
      e.add((math.atan2(math.sin(tg - tt), math.cos(tg - tt)) * 180 / math.pi).abs());
    }
    e.sort();
    best = math.min(best, e[e.length ~/ 2]);
  }
  return best;
}

double corr(List<double> a, List<double> b) {
  final n = a.length;
  final ma = a.reduce((x, y) => x + y) / n, mb = b.reduce((x, y) => x + y) / n;
  double s = 0, sa = 0, sb = 0;
  for (var i = 0; i < n; i++) {
    s += (a[i] - ma) * (b[i] - mb);
    sa += (a[i] - ma) * (a[i] - ma);
    sb += (b[i] - mb) * (b[i] - mb);
  }
  return s / math.sqrt(sa * sb);
}

MapResult run(List<double> angles, {int seed = 1, double angErr = 10, bool mirror = false, bool wrongDir = false, int n = 256}) {
  final rng = math.Random(seed);
  final tree = makeTree(n, rng);
  final views = <ViewData>[];
  for (var k = 0; k < angles.length; k++) {
    var real = angles[k] + (k > 0 ? (rng.nextDouble() * 2 - 1) * angErr : 0);
    if (wrongDir) real = -real;
    views.add(shoot(tree, real, angles[k], rng, mirror: mirror));
  }
  final r = buildMap(views, n);
  _last = (tree, views);
  return r;
}

late (List<List<double>>, List<ViewData>) _last;

void main() {
  test('одна лампа на снимке находится точно', () {
    const w = 160, h = 120;
    final rng = math.Random(3);
    final dark = Uint8List.fromList(List.generate(w * h, (_) => (30 + 4 * _gauss(rng)).round().clamp(0, 255)));
    final frame = Uint8List.fromList(dark);
    const cx = 77.3, cy = 41.6;
    for (var y = 30; y < 54; y++) {
      for (var x = 65; x < 90; x++) {
        final v = 170 * math.exp(-((x - cx) * (x - cx) + (y - cy) * (y - cy)) / (2 * 1.5 * 1.5));
        frame[y * w + x] = (frame[y * w + x] + v).round().clamp(0, 255);
      }
    }
    final s = findSingle(dark, frame, w, h, singleMinPeak);
    expect(s, isNotNull);
    expect((s!.x - cx).abs(), lessThan(0.7));
    expect((s.y - cy).abs(), lessThan(0.7));
    // темно - лампы не видно
    expect(findSingle(dark, Uint8List.fromList(dark), w, h, singleMinPeak), isNull);
  });

  test('выброс в цепочке убирается', () {
    final pts = {for (var i = 0; i < 20; i++) i: Spot(10.0 + i * 3, 50, 100)};
    pts[10] = const Spot(200, 200, 100); // блик далеко от соседей
    final c = removeChainOutliers(pts, 20);
    expect(c.containsKey(10), isFalse);
    expect(c.length, 19);
  });

  test('два выброса подряд и выброс на краю куска убираются', () {
    final pts = {for (var i = 0; i < 30; i++) i: Spot(10.0 + i * 3, 50, 100)};
    pts[10] = const Spot(200, 200, 100);
    pts[11] = const Spot(210, 20, 100);
    pts.remove(20); // кусок 21..29 начинается с выброса
    pts[21] = const Spot(5, 300, 100);
    pts[0] = const Spot(300, 300, 100); // выброс на самом краю цепочки
    final c = removeChainOutliers(pts, 30);
    for (final i in [0, 10, 11, 21]) {
      expect(c.containsKey(i), isFalse, reason: 'лампа $i');
    }
    expect(c.length, pts.length - 4);
  });

  test('одиночная точка между пропусками: настоящая остаётся, блик убирается', () {
    final pts = {for (var i = 0; i < 30; i++) i: Spot(10.0 + i * 3, 50, 100)};
    for (var i = 12; i < 18; i++) {
      pts.remove(i);
    }
    pts[15] = const Spot(55, 50, 100); // на своём месте
    expect(removeChainOutliers(pts, 30).containsKey(15), isTrue);
    pts[15] = const Spot(55, 400, 100); // далеко
    expect(removeChainOutliers(pts, 30).containsKey(15), isFalse);
  });

  test('маска контура', () {
    const q = [Pt(0.25, 0.25), Pt(0.75, 0.25), Pt(0.75, 0.75), Pt(0.25, 0.75)];
    final m = quadMask(q, 100, 100);
    expect(m[50 * 100 + 50], 1);
    expect(m[10 * 100 + 50], 0);
    expect(m[50 * 100 + 90], 0);
    final ones = m.where((v) => v == 1).length;
    expect(ones, inInclusiveRange(2400, 2600));
  });

  test('контур ёлки по миганию: блик на стене снаружи, лампы внутри', () {
    const w = 120, h = 160;
    final rng = math.Random(7);
    final img = Float64List(w * h);
    final lamps = <(double, double)>[];
    for (var k = 0; k < 120; k++) {
      final t = rng.nextDouble();
      final y = 30 + t * 100; // 30 - верх, 130 - низ
      final half = 4 + t * 36;
      lamps.add((60 + (rng.nextDouble() * 2 - 1) * half, y));
    }
    void blob(double cx, double cy, double amp, double sig) {
      for (var y = math.max(0, (cy - 4 * sig).floor()); y < math.min(h, (cy + 4 * sig).ceil()); y++) {
        for (var x = math.max(0, (cx - 4 * sig).floor()); x < math.min(w, (cx + 4 * sig).ceil()); x++) {
          img[y * w + x] += amp * math.exp(-((x - cx) * (x - cx) + (y - cy) * (y - cy)) / (2 * sig * sig));
        }
      }
    }
    for (final (x, y) in lamps) {
      blob(x, y, 200, 1.2);
    }
    blob(110, 40, 50, 3); // отсвет на стене
    final blinks = <(Uint8List, Uint8List)>[];
    for (var c = 0; c < 3; c++) {
      final dark = Uint8List(w * h), on = Uint8List(w * h);
      for (var i = 0; i < w * h; i++) {
        dark[i] = (20 + 3 * _gauss(rng)).round().clamp(0, 255);
        on[i] = (20 + img[i] + 3 * _gauss(rng)).round().clamp(0, 255);
      }
      blinks.add((dark, on));
    }
    final q = treeQuad(blinks, w, h)!;
    final m = quadMask(q, w, h);
    var inside = 0;
    for (final (x, y) in lamps) {
      if (m[y.round().clamp(0, h - 1) * w + x.round().clamp(0, w - 1)] == 1) inside++;
    }
    expect(inside, greaterThanOrEqualTo(lamps.length * 0.95));
    expect(m[40 * w + 110], 0);
    // в темноте ёлки нет - контура нет
    expect(treeQuad([(blinks[0].$1, blinks[0].$1)], w, h), isNull);
  });

  test('плоская карта повторяет снимок', () {
    final r = run([0], angErr: 0);
    final (tree, views) = _last;
    final seen = [for (final i in views[0].pts.keys) i];
    expect(corr([for (final i in seen) r.map[i][0].toDouble()], [for (final i in seen) tree[i][0]]).abs(), greaterThan(0.95));
    expect(corr([for (final i in seen) r.map[i][1].toDouble()], [for (final i in seen) tree[i][1]]), greaterThan(0.98));
  });

  test('ёлка у стены: 3 ракурса', () {
    final r = run([-45, 0, 45]);
    final (tree, views) = _last;
    expect(angleError(r, tree, views), lessThan(15));
  });

  test('ёлка в центре: 4 ракурса', () {
    final r = run([0, 90, 180, 270]);
    final (tree, views) = _last;
    expect(angleError(r, tree, views), lessThan(15));
    expect(r.aspect, inInclusiveRange(0.2, 0.6));
    // высота - почти точно
    final ids = [for (var i = 0; i < tree.length; i++) i];
    expect(corr([for (final i in ids) r.map[i][1].toDouble()], [for (final i in ids) tree[i][1]]), greaterThan(0.97));
  });

  test('обошли ёлку в другую сторону - определяется само', () {
    final r = run([0, 90, 180, 270], wrongDir: true, seed: 4);
    final (tree, views) = _last;
    expect(r.flipped, isTrue);
    expect(angleError(r, tree, views), lessThan(15));
  });

  test('зеркальная камера - исправляется отражением', () {
    final r = run([0, 90, 180, 270], mirror: true, seed: 5);
    final (tree, views) = _last;
    expect(angleError(r, tree, views), lessThan(15));
  });

  test('лампы сквозь ветки с обратной стороны не переезжают вперёд', () {
    for (final (angles, maxBad) in [([0.0, 90.0, 180.0, 270.0], 3.0), ([-45.0, 0.0, 45.0], 14.0)]) {
      double bad = 0;
      for (var seed = 1; seed <= 3; seed++) {
        final rng = math.Random(seed);
        final tree = makeTree(256, rng);
        final views = <ViewData>[];
        for (var k = 0; k < angles.length; k++) {
          final real = angles[k] + (k > 0 ? (rng.nextDouble() * 2 - 1) * 10 : 0);
          final v = shoot(tree, real, angles[k], rng, back: 0.3);
          views.add(ViewData(v.angle, removeChainOutliers(v.pts, 256), v.w, v.h));
        }
        final r = buildMap(views, 256);
        var wrong = 0;
        for (var i = 0; i < 256; i++) {
          final tt = math.atan2(tree[i][0], tree[i][2]);
          final tg = math.atan2(r.map[i][0] - 128.0, r.map[i][2] - 128.0);
          if ((math.atan2(math.sin(tg - tt), math.cos(tg - tt)) * 180 / math.pi).abs() > 60) wrong++;
        }
        bad += wrong / 256 * 100 / 3;
      }
      expect(bad, lessThan(maxBad), reason: 'ракурсов ${angles.length}: ламп не на той стороне $bad%');
    }
  });

  test('отражения карты', () {
    expect(mirrorX([[0, 10, 20]]), [[255, 10, 20]]);
    expect(flipY([[0, 10, 20]]), [[0, 245, 20]]);
  });
}
