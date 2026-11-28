// Протокол TreeLight v1. Должен совпадать с firmware/TreeLight/protocol.h
// Кадр: 'T' 'L' LEN DATA[LEN]; DATA[0] - команда, ответ - с тем же кодом.

import 'dart:typed_data';

const int tlPort = 8888;
const String tlMdnsService = '_treelight._tcp.local';
const int maxPayload = 128;
const int _t = 0x54; // 'T'
const int _l = 0x4C; // 'L'

abstract class Cmd {
  static const info = 0x01;
  static const state = 0x02;
  static const setValue = 0x03;
  static const next = 0x04;
  static const ping = 0x05;
  static const wifiSet = 0x06;
  static const reboot = 0x07;
  static const diag = 0x08;
  static const effGet = 0x10;
  static const effSet = 0x11;
  static const effPreview = 0x12;
  static const effFavs = 0x13;
  static const textGet = 0x14; // 1.5+
  static const textSet = 0x15; // 1.5+
  static const calBegin = 0x20;
  static const calShow = 0x21;
  static const calEnd = 0x22;
  static const mapPut = 0x23;
  static const mapSave = 0x24;
  static const mapGet = 0x25;
  static const mapReload = 0x26;
  static const test = 0x27;
}

abstract class SetKey {
  static const power = 0;
  static const bright = 1;
  static const ledCount = 2;
  static const auto = 3;
  static const random = 4;
  static const period = 5;
  static const offOn = 6;
  static const offMin = 7;
  static const chip = 8;
  static const order = 9;
  static const effect = 10;
}

/// Режим карты.
abstract class MapMode {
  static const none = 0; // не калибровано
  static const flat = 1; // 1 ракурс
  static const wall = 2; // 3 ракурса, у стены
  static const room = 3; // 4 ракурса, в центре комнаты
}

/// Режимы CMD_CAL_SHOW.
abstract class CalShow {
  static const off = 0;
  static const all = 1;
  static const pattern = 2;
  static const single = 3;
}

/// Тесты CMD_TEST.
abstract class TestKind {
  static const colors = 0;
  static const leftRight = 1;
  static const bottomTop = 2;
  static const backFront = 3;
  static const clockwise = 4;
}

Uint8List encodeFrame(List<int> data) {
  if (data.isEmpty || data.length > maxPayload) {
    throw ArgumentError('длина кадра 1..$maxPayload');
  }
  return Uint8List.fromList([_t, _l, data.length, ...data]);
}

/// Разбор потока TCP на кадры (склейка, дробление, мусор).
class FrameParser {
  final List<int> _buf = [];

  /// Добавить принятые байты, вернуть готовые кадры (DATA без заголовка).
  List<List<int>> add(List<int> chunk) {
    _buf.addAll(chunk);
    final out = <List<int>>[];
    while (true) {
      var start = -1;
      for (var i = 0; i + 1 < _buf.length; i++) {
        if (_buf[i] == _t && _buf[i + 1] == _l) {
          start = i;
          break;
        }
      }
      if (start < 0) {
        if (_buf.isNotEmpty && _buf.last == _t) {
          _buf.removeRange(0, _buf.length - 1);
        } else {
          _buf.clear();
        }
        return out;
      }
      if (start > 0) _buf.removeRange(0, start);
      if (_buf.length < 3) return out;
      final len = _buf[2];
      if (len == 0 || len > maxPayload) {
        _buf.removeAt(0);
        continue;
      }
      if (_buf.length < 3 + len) return out;
      out.add(_buf.sublist(3, 3 + len));
      _buf.removeRange(0, 3 + len);
    }
  }

  void clear() => _buf.clear();
}

/// Ответ на CMD_INFO.
class DeviceInfo {
  final int proto, verMajor, verMinor, ledMax, chipCount, effTypes, palettes;
  final bool apMode;
  final String name;
  const DeviceInfo({
    required this.proto,
    required this.verMajor,
    required this.verMinor,
    required this.ledMax,
    required this.chipCount,
    required this.effTypes,
    required this.palettes,
    required this.apMode,
    required this.name,
  });

  static DeviceInfo? parse(List<int> d) {
    if (d.length < 10 || d[0] != Cmd.info) return null;
    return DeviceInfo(
      proto: d[1],
      verMajor: d[2],
      verMinor: d[3],
      ledMax: d[4] | (d[5] << 8),
      chipCount: d[6],
      effTypes: d[7],
      palettes: d[8],
      apMode: d[9] != 0,
      name: String.fromCharCodes(d.sublist(10)),
    );
  }

  String get version => '$verMajor.$verMinor';
}

/// Ответ CMD_DIAG: почему гирлянда перезагружалась в последний раз и сколько работает.
class DeviceDiag {
  final int reason, exccause, uptime, heap, maxBlock;
  final String text;
  const DeviceDiag(this.reason, this.exccause, this.uptime, this.heap, this.maxBlock, this.text);

  static DeviceDiag? parse(List<int> d) {
    if (d.length < 11 || d[0] != Cmd.diag) return null;
    return DeviceDiag(d[1], d[2], d[3] | (d[4] << 8) | (d[5] << 16) | (d[6] << 24), d[7] | (d[8] << 8),
        d[9] | (d[10] << 8), String.fromCharCodes(d.sublist(11)));
  }

  /// Причина по-русски и что с ней делать.
  (String, String) get explain => switch (reason) {
        0 => ('Включение питания', 'Обычный запуск. Если гирлянда перезагружается сама с этой причиной - '
            'проседает питание: проверьте блок питания (с запасом по току) и подайте питание ленты с двух концов.'),
        1 => ('Аппаратный сторожевой таймер', 'Прошивка зависла. Сообщите версию прошивки и что делали в этот момент.'),
        2 => ('Сбой программы (код $exccause)', 'Ошибка в прошивке. Сообщите код и что делали в этот момент.'),
        3 => ('Программный сторожевой таймер', 'Прошивка надолго заняла процессор. Сообщите, что делали в этот момент.'),
        4 => ('Перезагрузка по команде', 'Перезагрузили из приложения, после смены настроек или обновления прошивки.'),
        5 => ('Выход из сна', ''),
        6 => ('Кнопка RESET или скачок питания', 'Если кнопку не нажимали - проверьте питание и провода.'),
        _ => (text, ''),
      };

  String get uptimeText {
    final d = uptime ~/ 86400, h = uptime ~/ 3600 % 24, m = uptime ~/ 60 % 60;
    if (d > 0) return '$d д $h ч';
    if (h > 0) return '$h ч $m мин';
    return '$m мин ${uptime % 60} с';
  }
}

/// Ответ/рассылка CMD_STATE.
class DeviceState {
  final bool power;
  final int bright;
  final int ledCount;
  final bool autoSwitch, random;
  final int period;
  final bool offOn;
  final int offMin;
  final int chip, order;
  final int effect;
  final int mapMode;
  final bool calibrating;
  final bool previewing;

  const DeviceState({
    this.power = false,
    this.bright = 0,
    this.ledCount = 0,
    this.autoSwitch = false,
    this.random = false,
    this.period = 1,
    this.offOn = false,
    this.offMin = 60,
    this.chip = 0,
    this.order = 0,
    this.effect = 0,
    this.mapMode = MapMode.none,
    this.calibrating = false,
    this.previewing = false,
  });

  static DeviceState? parse(List<int> d) {
    if (d.length < 16 || d[0] != Cmd.state) return null;
    return DeviceState(
      power: d[1] != 0,
      bright: d[2],
      ledCount: d[3] | (d[4] << 8),
      autoSwitch: d[5] != 0,
      random: d[6] != 0,
      period: d[7],
      offOn: d[8] != 0,
      offMin: d[9],
      chip: d[10],
      order: d[11],
      effect: d[12],
      mapMode: d[13],
      calibrating: d[14] != 0,
      previewing: d[15] != 0,
    );
  }

  DeviceState copyWith({bool? power, int? bright, int? ledCount, bool? autoSwitch, bool? random, int? period, bool? offOn, int? offMin, int? chip, int? order, int? effect}) =>
      DeviceState(
        power: power ?? this.power,
        bright: bright ?? this.bright,
        ledCount: ledCount ?? this.ledCount,
        autoSwitch: autoSwitch ?? this.autoSwitch,
        random: random ?? this.random,
        period: period ?? this.period,
        offOn: offOn ?? this.offOn,
        offMin: offMin ?? this.offMin,
        chip: chip ?? this.chip,
        order: order ?? this.order,
        effect: effect ?? this.effect,
        mapMode: mapMode,
        calibrating: calibrating,
        previewing: previewing,
      );
}

/// Настройки одного эффекта.
/// Бегущая строка: настройки одного текста (CMD_TEXT_GET / CMD_TEXT_SET).
class TextParams {
  final int index; // 0..textSlots-1
  final bool fav;
  final int speed; // 128 + уровень -8..+8
  final List<int> bg, fg; // RGB
  /// Ламп по высоте ёлки - прошивка (1.7+) считает по карте и сообщает в ответе; в гирлянду не отправляется.
  final int rows;
  final List<int> glyphs; // номера символов шрифта
  const TextParams(this.index, {this.fav = false, this.speed = 131, this.bg = const [8, 49, 66], this.fg = const [255, 255, 255], this.rows = 0, this.glyphs = const []});

  static TextParams? parse(List<int> d) {
    if (d.length < 12 || d[0] != Cmd.textGet) return null;
    final len = d[11];
    if (d.length < 12 + len) return null;
    return TextParams(d[1],
        fav: d[2] != 0, speed: d[3], bg: d.sublist(4, 7), fg: d.sublist(7, 10), rows: d[10] >= 8 ? d[10] : 0, glyphs: d.sublist(12, 12 + len));
  }

  List<int> encode() => [Cmd.textSet, index, fav ? 1 : 0, speed, ...bg, ...fg, 0, glyphs.length, ...glyphs];

  TextParams copyWith({bool? fav, int? speed, List<int>? bg, List<int>? fg, int? rows, List<int>? glyphs}) => TextParams(index,
      fav: fav ?? this.fav, speed: speed ?? this.speed, bg: bg ?? this.bg, fg: fg ?? this.fg, rows: rows ?? this.rows, glyphs: glyphs ?? this.glyphs);
}

class EffectParams {
  final int index;
  final bool fav;
  final int scale, speed;
  const EffectParams(this.index, this.fav, this.scale, this.speed);

  static EffectParams? parse(List<int> d) {
    if (d.length < 5 || d[0] != Cmd.effGet) return null;
    return EffectParams(d[1], d[2] != 0, d[3], d[4]);
  }
}
