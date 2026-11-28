import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/device_service.dart';
import 'widgets/common.dart';

/// Обновление прошивки гирлянды по воздуху.
class FirmwarePage extends StatefulWidget {
  const FirmwarePage({super.key});
  @override
  State<FirmwarePage> createState() => _FirmwarePageState();
}

enum _St { idle, uploading, rebooting, done, error }

class _FirmwarePageState extends State<FirmwarePage> {
  _St _st = _St.idle;
  String? _fileName;
  Uint8List? _bin;
  FirmwareMark? _mark; // метка версии в выбранном файле (null - не нашлась)
  double _progress = 0;
  String? _error;
  String? _oldVersion;
  final _pass = TextEditingController();
  bool _showPass = false;

  @override
  void initState() {
    super.initState();
    context.read<DeviceService>().loadOtaPassword().then((p) {
      if (mounted) _pass.text = p;
    });
  }

  @override
  void dispose() {
    _pass.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
    final f = r?.files.single;
    if (f == null || f.bytes == null) return;
    final b = f.bytes!;
    String? err;
    if (!f.name.toLowerCase().endsWith('.bin')) {
      err = 'Нужен файл с расширением .bin';
    } else if (b.isEmpty || b[0] != 0xE9) {
      err = 'Это не прошивка ESP8266 (файл должен начинаться с байта 0xE9)';
    } else if (b.length > 1024 * 1024) {
      err = 'Файл слишком большой (${b.length ~/ 1024} КБ)';
    }
    setState(() {
      _error = err;
      _fileName = f.name;
      _bin = err == null ? b : null;
      _mark = err == null ? FirmwareMark.find(b) : null;
    });
  }

  Future<void> _upload() async {
    final dev = context.read<DeviceService>();
    final bin = _bin;
    if (bin == null) return;
    setState(() {
      _error = null;
      _progress = 0;
    });
    final space = await dev.firmwareSpace();
    if (space != null && bin.length > space) {
      setState(() => _error = 'Не хватает места: файл ${bin.length ~/ 1024} КБ, свободно ${space ~/ 1024} КБ. '
          'Прошейте через USB с разметкой флеша «4MB (FS:2MB OTA:~1019KB)».');
      return;
    }
    if (!await dev.checkOtaPassword(_pass.text)) {
      setState(() => _error = 'Неверный пароль обновления (или гирлянда недоступна). Пароль задаётся в прошивке: TL_OTA_PASS.');
      return;
    }
    await dev.saveOtaPassword(_pass.text);
    if (!mounted) return;
    // проверка совместимости файла с гирляндой и приложением
    final m = _mark;
    final cur = dev.info;
    var title = 'Обновить прошивку?';
    var ok = 'Обновить';
    final warn = <String>[];
    if (m == null) {
      warn.add('В файле нет метки TreeLight. Это другая прошивка или TreeLight старее 1.5. '
          'Если это не TreeLight, гирлянда перестанет работать с приложением и вернуть её можно будет только через USB.');
    } else {
      if (m.proto != DeviceService.appProto) {
        warn.add('Прошивка ${m.version} говорит на другой версии протокола (${m.proto}), это приложение (${DeviceService.appProto}) '
            'не сможет ею управлять.');
      }
      if (cur != null) {
        final c = m.compareTo(cur.verMajor, cur.verMinor);
        if (c < 0) {
          title = 'Откатить прошивку?';
          ok = 'Откатить';
          warn.add('В файле версия ${m.version}, а в гирлянде сейчас ${cur.version} - это шаг назад.');
        } else if (c == 0) {
          title = 'Перепрошить ту же версию?';
          ok = 'Перепрошить';
          warn.add('В гирлянде уже ${cur.version}.');
        }
      }
    }
    if (!mounted) return;
    if (!await confirm(context, title,
        '${warn.isEmpty ? '' : '${warn.join('\n\n')}\n\n'}Файл: $_fileName (${bin.length ~/ 1024} КБ'
        '${m == null ? '' : ', версия ${m.version}'}).\n\nНе выключайте гирлянду, пока идёт обновление (до минуты). Настройки и карта ёлки сохранятся.',
        ok: ok)) {
      return;
    }
    _oldVersion = dev.info?.version;
    setState(() => _st = _St.uploading);
    final err = await dev.uploadFirmware(bin, _pass.text, (p) {
      if (mounted) setState(() => _progress = p);
    });
    if (!mounted) return;
    setState(() {
      _st = err == null ? _St.rebooting : _St.error;
      _error = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final dev = context.watch<DeviceService>();
    // гирлянда вернулась после перезагрузки
    if (_st == _St.rebooting && dev.connected && !dev.rebooting) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _st = _St.done);
      });
    }
    final busy = _st == _St.uploading || _st == _St.rebooting;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Обновление прошивки')),
        body: ListView(children: [
          Card(
            margin: const EdgeInsets.all(16),
            child: ListTile(
              leading: const Icon(Icons.memory),
              title: Text(dev.info?.name ?? 'Гирлянда'),
              subtitle: Text('Версия прошивки: ${dev.info?.version ?? '—'}'),
            ),
          ),
          if (_st == _St.uploading) ...[
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                LinearProgressIndicator(value: _progress),
                const SizedBox(height: 8),
                Text('Загружаю: ${(_progress * 100).round()}%'),
                const SizedBox(height: 8),
                const Text('Не выключайте гирлянду и не закрывайте приложение. На ленте - синяя полоска прогресса.'),
              ]),
            ),
          ] else if (_st == _St.rebooting) ...[
            const Padding(
              padding: EdgeInsets.all(24),
              child: Column(children: [
                CircularProgressIndicator(),
                SizedBox(height: 16),
                Text('Прошивка загружена. Гирлянда перезагружается и сейчас снова появится на связи…', textAlign: TextAlign.center),
              ]),
            ),
          ] else if (_st == _St.done) ...[
            HelpCard(
              icon: Icons.check_circle,
              title: 'Готово!',
              lines: [
                _oldVersion == dev.info?.version
                    ? 'Гирлянда снова на связи. Версия не изменилась (${dev.info?.version}) - возможно, загружена та же прошивка.'
                    : 'Прошивка обновлена: $_oldVersion → ${dev.info?.version}.',
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Закрыть')),
            ),
          ] else ...[
            if (_error != null) HelpCard(icon: Icons.error_outline, title: 'Не получилось', lines: [_error!]),
            const SectionTitle('Файл прошивки'),
            ListTile(
              leading: const Icon(Icons.insert_drive_file_outlined),
              title: Text(_fileName ?? 'Файл не выбран'),
              subtitle: _bin == null
                  ? null
                  : Text('${_bin!.length ~/ 1024} КБ, ${_mark == null ? 'версия не указана (не TreeLight или старее 1.5)' : 'TreeLight ${_mark!.version}'}'),
              trailing: OutlinedButton(onPressed: _pick, child: const Text('Выбрать .bin')),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _pass,
                obscureText: !_showPass,
                decoration: InputDecoration(
                  labelText: 'Пароль обновления',
                  helperText: 'Задан в прошивке (TL_OTA_PASS), по умолчанию treelight',
                  suffixIcon: IconButton(
                    icon: Icon(_showPass ? Icons.visibility_off : Icons.visibility),
                    onPressed: () => setState(() => _showPass = !_showPass),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.icon(
                onPressed: _bin != null && dev.connected ? _upload : null,
                icon: const Icon(Icons.system_update_alt),
                label: const Text('Обновить'),
              ),
            ),
            const HelpCard(
              icon: Icons.help_outline,
              title: 'Где взять файл .bin',
              lines: [
                'Arduino IDE: откройте скетч TreeLight → Скетч → «Экспорт бинарного файла». Файл TreeLight.ino.bin появится в папке build рядом со скетчем. Перекиньте его на телефон.',
                'Настройки, Wi-Fi и карта ёлки при обновлении сохраняются.',
              ],
            ),
            const HelpCard(
              icon: Icons.devices_other,
              title: 'Другие способы',
              lines: [
                'Из Arduino IDE по сети: Инструменты → Порт → сетевой порт «treelight-…» → Загрузить. IDE спросит пароль.',
                'Из браузера: откройте http://<IP гирлянды>/update (логин admin и пароль обновления).',
                'Если обновление сорвалось и гирлянда не загружается - прошейте её через USB, как в первый раз.',
              ],
            ),
          ],
        ]),
      ),
    );
  }
}

/// Метка версии в файле прошивки: "TLFW:1.5:1:TreeLight" (прошивка 1.5+).
class FirmwareMark {
  final int major, minor, proto;
  const FirmwareMark(this.major, this.minor, this.proto);

  String get version => '$major.$minor';
  int compareTo(int maj, int min) => (major * 1000 + minor) - (maj * 1000 + min);

  static final _re = RegExp(r'TLFW:(\d+)\.(\d+):(\d+):TreeLight');

  static FirmwareMark? find(Uint8List bin) {
    final m = _re.firstMatch(latin1.decode(bin, allowInvalid: true));
    if (m == null) return null;
    return FirmwareMark(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
  }
}
