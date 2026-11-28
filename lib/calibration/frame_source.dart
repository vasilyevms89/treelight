// Кадры с камеры для калибровки: яркость (luma), до 640 px по длинной стороне,
// повёрнутые так, как пользователь видит превью (портрет).
//
// Телефоны: видеопоток (startImageStream) - быстро, кадр через ~2 кадра после команды.
// Windows/вебкамера: потока нет - делаем снимки (takePicture), медленнее, но работает.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

class LumaFrame {
  final Uint8List data;
  final int w, h;
  const LumaFrame(this.data, this.w, this.h);
}

class FrameSource {
  final CameraDescription camera;
  late final CameraController controller;
  bool _streaming = false;
  int _counter = 0;
  _FrameWaiter? _waiter;
  static const int maxSide = 640;

  FrameSource(this.camera) {
    controller = CameraController(
      camera,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: (!kIsWeb && Platform.isAndroid) ? ImageFormatGroup.yuv420 : ImageFormatGroup.bgra8888,
    );
  }

  bool get isStreaming => _streaming;

  /// Фронтальная камера на телефоне показывает превью зеркально - кадры приводим к превью.
  bool get _mirror => camera.lensDirection == CameraLensDirection.front && !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<void> start() async {
    await controller.initialize();
    if (controller.supportsImageStreaming() && !kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      await controller.startImageStream(_onImage);
      _streaming = true;
    }
  }

  void _onImage(CameraImage image) {
    _counter++;
    final w = _waiter;
    if (w != null && _counter >= w.target && !w.c.isCompleted) {
      _waiter = null;
      try {
        w.c.complete(_convertStream(image));
      } catch (e) {
        w.c.completeError(e);
      }
    }
  }

  /// Следующий кадр, снятый не раньше чем через [skip] кадров после вызова
  /// (лента уже переключилась - вызывать после подтверждения от гирлянды).
  Future<LumaFrame> next({int skip = 2}) async {
    if (_streaming) {
      final waiter = _FrameWaiter(_counter + skip + 1);
      _waiter = waiter;
      return waiter.c.future.timeout(const Duration(seconds: 5));
    }
    // без потока: короткая пауза и снимок
    await Future.delayed(Duration(milliseconds: 120 * skip));
    final file = await controller.takePicture();
    final bytes = await file.readAsBytes();
    try {
      await File(file.path).delete();
    } catch (_) {}
    return compute(_decodeJpeg, bytes);
  }

  /// Навести фокус и экспозицию на точку (0..1 по ширине и высоте превью), как "тап" в камере.
  Future<void> focusAt(double x, double y) async {
    final p = Offset(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));
    await refocus();
    try {
      if (controller.value.focusPointSupported) await controller.setFocusPoint(p);
    } catch (_) {}
    try {
      if (controller.value.exposurePointSupported) await controller.setExposurePoint(p);
    } catch (_) {}
  }

  /// Снять фиксацию: камера снова сама подстраивает фокус и экспозицию.
  Future<void> refocus() async {
    try {
      await controller.setFocusMode(FocusMode.auto);
    } catch (_) {}
    try {
      await controller.setExposureMode(ExposureMode.auto);
    } catch (_) {}
  }

  Future<void> lockExposure(bool lock) async {
    try {
      await controller.setExposureMode(lock ? ExposureMode.locked : ExposureMode.auto);
    } catch (_) {}
    try {
      await controller.setFocusMode(lock ? FocusMode.locked : FocusMode.auto);
    } catch (_) {}
  }

  Future<void> dispose() async {
    _waiter = null;
    try {
      if (_streaming) await controller.stopImageStream();
    } catch (_) {}
    await controller.dispose();
  }

  LumaFrame _convertStream(CameraImage image) {
    final p = image.planes[0];
    final sw = image.width, sh = image.height;
    final bgra = image.format.group == ImageFormatGroup.bgra8888;
    final f = math.max(1, (math.max(sw, sh) / maxSide).ceil());
    final w = sw ~/ f, h = sh ~/ f;
    final out = Uint8List(w * h);
    final bytes = p.bytes;
    final stride = p.bytesPerRow;
    final px = bgra ? 4 : (p.bytesPerPixel ?? 1);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var sum = 0;
        for (var yy = 0; yy < f; yy++) {
          final row = (y * f + yy) * stride;
          for (var xx = 0; xx < f; xx++) {
            final o = row + (x * f + xx) * px;
            if (bgra) {
              sum += (bytes[o + 2] * 77 + bytes[o + 1] * 150 + bytes[o] * 29) >> 8;
            } else {
              sum += bytes[o];
            }
          }
        }
        out[y * w + x] = sum ~/ (f * f);
      }
    }
    return orient(out, w, h, camera.sensorOrientation, _mirror);
  }
}

class _FrameWaiter {
  final int target;
  final Completer<LumaFrame> c = Completer();
  _FrameWaiter(this.target);
}

/// Поворот по часовой на [rotation] градусов и зеркало по горизонтали.
LumaFrame orient(Uint8List src, int w, int h, int rotation, bool mirror) {
  final rot = ((rotation % 360) + 360) % 360;
  if (rot == 0 && !mirror) return LumaFrame(src, w, h);
  final nw = (rot == 90 || rot == 270) ? h : w;
  final nh = (rot == 90 || rot == 270) ? w : h;
  final out = Uint8List(nw * nh);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      int nx, ny;
      switch (rot) {
        case 90:
          nx = h - 1 - y;
          ny = x;
        case 180:
          nx = w - 1 - x;
          ny = h - 1 - y;
        case 270:
          nx = y;
          ny = w - 1 - x;
        default:
          nx = x;
          ny = y;
      }
      if (mirror) nx = nw - 1 - nx;
      out[ny * nw + nx] = src[y * w + x];
    }
  }
  return LumaFrame(out, nw, nh);
}

LumaFrame _decodeJpeg(Uint8List bytes) {
  var im = img.decodeImage(bytes);
  if (im == null) throw Exception('не удалось прочитать снимок');
  im = img.bakeOrientation(im);
  final f = math.max(1, (math.max(im.width, im.height) / FrameSource.maxSide).ceil());
  if (f > 1) {
    im = img.copyResize(im, width: im.width ~/ f, height: im.height ~/ f, interpolation: img.Interpolation.average);
  }
  final out = Uint8List(im.width * im.height);
  var i = 0;
  for (final p in im) {
    out[i++] = ((p.r * 77 + p.g * 150 + p.b * 29) ~/ 256).clamp(0, 255);
  }
  return LumaFrame(out, im.width, im.height);
}

/// Картинка для показа найденных точек: серый кадр в RGBA.
Uint8List lumaToRgba(LumaFrame f) {
  final out = Uint8List(f.w * f.h * 4);
  for (var i = 0; i < f.w * f.h; i++) {
    final v = f.data[i];
    out[i * 4] = v;
    out[i * 4 + 1] = v;
    out[i * 4 + 2] = v;
    out[i * 4 + 3] = 255;
  }
  return out;
}
