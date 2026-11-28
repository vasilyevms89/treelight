import 'package:flutter_test/flutter_test.dart';
import 'package:treelight/protocol/protocol.dart';

void main() {
  test('кадр кодируется', () {
    expect(encodeFrame([5]), [0x54, 0x4C, 1, 5]);
  });

  test('разбор: дробление, склейка, мусор', () {
    final p = FrameParser();
    final f = [...encodeFrame([5]), ...encodeFrame([2, 1, 2])];
    final out = <List<int>>[];
    for (final b in [0x00, 0x54, 0x54, 0x4C, 0x00, ...f]) {
      out.addAll(p.add([b]));
    }
    expect(out, [
      [5],
      [2, 1, 2]
    ]);
    expect(p.add([...encodeFrame([1]), ...encodeFrame([7])]), [
      [1],
      [7]
    ]);
  });

  test('состояние', () {
    final s = DeviceState.parse([Cmd.state, 1, 200, 0x2C, 0x01, 1, 0, 3, 0, 60, 1, 2, 17, MapMode.room, 0, 1])!;
    expect(s.power, isTrue);
    expect(s.bright, 200);
    expect(s.ledCount, 300);
    expect(s.chip, 1);
    expect(s.order, 2);
    expect(s.effect, 17);
    expect(s.mapMode, MapMode.room);
    expect(s.previewing, isTrue);
  });

  test('инфо', () {
    final i = DeviceInfo.parse([Cmd.info, 1, 1, 0, 0xF4, 0x01, 13, 7, 12, 0, ...'treelight-abc'.codeUnits])!;
    expect(i.ledMax, 500);
    expect(i.chipCount, 13);
    expect(i.name, 'treelight-abc');
  });

  test('диагностика', () {
    final d = DeviceDiag.parse([Cmd.diag, 1, 0, 0x10, 0x0E, 0, 0, 0x40, 0x9C, 0x00, 0x7D, ...'Hardware Watchdog'.codeUnits])!;
    expect(d.reason, 1);
    expect(d.uptime, 3600);
    expect(d.heap, 40000);
    expect(d.maxBlock, 32000);
    expect(d.text, 'Hardware Watchdog');
    expect(d.uptimeText, '1 ч 0 мин');
    expect(d.explain.$1, contains('сторожевой'));
    expect(DeviceDiag.parse([Cmd.diag, 1]), isNull);
  });

  test('бегущая строка: кадр текста туда и обратно', () {
    const t = TextParams(3, fav: true, speed: 125, bg: [8, 49, 66], fg: [255, 255, 255], rows: 16, glyphs: [1, 2, 3]);
    final e = t.encode();
    expect(e, [Cmd.textSet, 3, 1, 125, 8, 49, 66, 255, 255, 255, 0, 3, 1, 2, 3]); // ламп по высоте в гирлянду не отправляется
    final back = TextParams.parse([Cmd.textGet, ...e.sublist(1, 10), 16, ...e.sublist(11)])!;
    expect(back.index, 3);
    expect(back.fav, isTrue);
    expect(back.speed, 125);
    expect(back.bg, [8, 49, 66]);
    expect(back.rows, 16);
    expect(back.glyphs, [1, 2, 3]);
    expect(TextParams.parse([Cmd.textGet, 0, 0]), isNull);
  });
}
