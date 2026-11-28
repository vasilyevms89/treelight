// Не давать экрану гаснуть (Android: FLAG_KEEP_SCREEN_ON через MainActivity.kt).
// На время калибровки: если экран погаснет, камера остановится и съёмка зависнет.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const MethodChannel _screen = MethodChannel('treelight/screen');

Future<void> keepScreenOn(bool on) async {
  try {
    await _screen.invokeMethod('keepOn', on);
  } on MissingPluginException {
    // Windows и др. - нечего делать
  } catch (e) {
    debugPrint('keepScreenOn: $e');
  }
}
