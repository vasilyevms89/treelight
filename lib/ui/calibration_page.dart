import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../calibration/calib_math.dart';
import '../calibration/calib_session.dart';
import '../calibration/frame_source.dart';
import '../models/catalog.dart';
import '../protocol/protocol.dart';
import '../services/device_service.dart';
import '../services/screen.dart';
import 'widgets/common.dart';
import 'widgets/tree_view.dart';

enum _Stage { mode, aim, preparing, contour, capturing, review, processing, result, verifyX, verifyY, saving, done, error }

class CalibrationPage extends StatefulWidget {
  const CalibrationPage({super.key});
  @override
  State<CalibrationPage> createState() => _CalibrationPageState();
}

class _CalibrationPageState extends State<CalibrationPage> {
  _Stage _stage = _Stage.mode;
  CalibMode? _mode;
  int _brightIdx = 1;
  static const _brights = [60, 120, 200];
  static const _brightNames = ['Тусклая', 'Обычная', 'Яркая'];
  bool _fast = true; // «Быстро» / «Наглядно»

  List<CameraDescription> _cams = [];
  int _camIdx = 0;
  FrameSource? _src;
  String? _camError;

  int _view = 0;
  final List<ViewResult?> _results = [];
  ViewCapture? _capture;
  ui.Image? _reviewImage;
  Prepared? _prep;
  List<Pt> _quad = fullFrame;
  ui.Image? _contourImage;
  bool _began = false;

  List<List<int>>? _map;
  int _missing = 0;
  int _rejected = 0;
  double _aspect = 1 / 3;
  String? _error;

  late final DeviceService _dev;

  @override
  void initState() {
    super.initState();
    _dev = context.read<DeviceService>();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    keepScreenOn(true); // экран не гаснет, пока открыта калибровка
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    keepScreenOn(false);
    _capture?.cancel();
    _src?.dispose();
    if (_began && _stage != _Stage.done) {
      _dev.reloadMap();
      _dev.calEnd();
    }
    super.dispose();
  }

  int get _ledCount => _dev.state.ledCount;

  // ------------------------------------------------------------ камера
  Future<void> _openCamera() async {
    try {
      _cams = await availableCameras();
      if (_cams.isEmpty) throw Exception('Камера не найдена');
      final back = _cams.indexWhere((c) => c.lensDirection == CameraLensDirection.back);
      _camIdx = back >= 0 ? back : 0;
      await _startCam();
    } catch (e) {
      setState(() => _camError = _camMessage(e));
    }
  }

  Future<void> _startCam() async {
    final old = _src;
    _src = null;
    setState(() {});
    await old?.dispose();
    final s = FrameSource(_cams[_camIdx]);
    try {
      await s.start();
      if (!mounted) {
        await s.dispose();
        return;
      }
      setState(() {
        _src = s;
        _camError = null;
      });
    } catch (e) {
      await s.dispose();
      if (mounted) setState(() => _camError = _camMessage(e));
    }
  }

  String _camMessage(Object e) {
    final t = e.toString();
    if (t.contains('AccessDenied') || t.contains('permission')) {
      return 'Нет доступа к камере. Разрешите доступ к камере для TreeLight в настройках телефона.';
    }
    return 'Не удалось открыть камеру: $t';
  }

  // ------------------------------------------------------------ шаги
  Future<void> _chooseMode(CalibMode m) async {
    setState(() {
      _mode = m;
      _view = 0;
      _results
        ..clear()
        ..addAll(List.filled(m.angles.length, null));
      _stage = _Stage.aim;
    });
    if (_src == null) await _openCamera();
    await _lightForAiming();
  }

  /// Пока наводят камеру - вся гирлянда горит белым: видно, что ёлка в рамке,
  /// и камере есть на чём сфокусироваться.
  Future<void> _lightForAiming() async {
    if (_ledCount < 2) return;
    if (!_began) {
      if (!await _dev.calBegin(_brights[_brightIdx])) return;
      _began = true;
    }
    await _dev.calShow(CalShow.all);
  }

  Offset? _focusMark;

  Future<void> _tapFocus(Offset local, Size size) async {
    final s = _src;
    if (s == null || _stage != _Stage.aim) return;
    setState(() => _focusMark = local);
    await s.focusAt(local.dx / size.width, local.dy / size.height);
    await Future.delayed(const Duration(milliseconds: 900));
    if (mounted) setState(() => _focusMark = null);
  }

  /// Шаг 1: фокус, мигание, контур ёлки.
  Future<void> _shoot() async {
    final src = _src;
    if (src == null) return;
    setState(() => _stage = _Stage.preparing);
    try {
      if (_ledCount < 2) throw Exception('Сначала укажите количество светодиодов в настройках');
      if (!_began) {
        if (!await _dev.calBegin(_brights[_brightIdx])) throw Exception('Гирлянда не отвечает');
        _began = true;
      }
      final cap = ViewCapture(_dev, src, _ledCount, fast: _fast);
      _capture = cap;
      setState(() {});
      final p = await cap.prepare();
      _prep = p;
      _quad = p.quad;
      _contourImage = await _toImage(p.allOn);
      if (mounted) setState(() => _stage = _Stage.contour);
    } catch (e) {
      await _capture?.release();
      _capture = null;
      await _failed(e);
    }
  }

  /// Шаг 2: лампы по одной внутри контура.
  Future<void> _capturePoints() async {
    final cap = _capture, p = _prep;
    if (cap == null || p == null) return;
    setState(() => _stage = _Stage.capturing);
    try {
      final r = await cap.capture(p, _quad);
      _results[_view] = r;
      _reviewImage = await _toImage(r.preview);
      if (mounted) setState(() => _stage = _Stage.review);
    } catch (e) {
      await _failed(e);
    } finally {
      _capture = null;
    }
  }

  /// Вернуться к наведению (отмена из контура).
  Future<void> _backToAim() async {
    final cap = _capture;
    _capture = null;
    cap?.cancel();
    await cap?.release();
    if (mounted) setState(() => _stage = _Stage.aim);
    await _lightForAiming();
  }

  Future<void> _failed(Object e) async {
    if (e is! CalibCancelled && mounted) {
      _error = '$e';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Ошибка: $e')));
    }
    if (mounted) setState(() => _stage = _Stage.aim);
    await _lightForAiming();
  }

  Future<ui.Image> _toImage(LumaFrame f) {
    final c = Completer<ui.Image>();
    ui.decodeImageFromPixels(lumaToRgba(f), f.w, f.h, ui.PixelFormat.rgba8888, c.complete);
    return c.future;
  }

  Future<void> _nextView() async {
    if (_view + 1 < _mode!.angles.length) {
      setState(() {
        _view++;
        _stage = _Stage.aim;
      });
      await _lightForAiming();
    } else {
      await _process();
    }
  }

  Future<void> _process() async {
    setState(() => _stage = _Stage.processing);
    await _src?.dispose();
    _src = null;
    try {
      final m = _mode!;
      final views = [
        for (var k = 0; k < m.angles.length; k++)
          ViewData(m.angles[k], _results[k]!.pts, _results[k]!.preview.w, _results[k]!.preview.h)
      ];
      final r = buildMap(views, _ledCount); // простая геометрия - мгновенно
      _map = r.map;
      _missing = r.missing;
      _rejected = r.rejected;
      _aspect = r.aspect;
      if (!await _dev.putMap(_map!, m.id)) throw Exception('Не удалось передать карту в гирлянду');
      if (mounted) setState(() => _stage = _Stage.result);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _stage = _Stage.error;
        });
      }
    }
  }

  Future<void> _verify(_Stage st) async {
    setState(() => _stage = st);
    _dev.runTest(st == _Stage.verifyX ? TestKind.leftRight : TestKind.bottomTop);
  }

  Future<void> _answer(bool correct) async {
    if (!correct) {
      if (_stage == _Stage.verifyX) {
        _map = mirrorX(_map!);
      } else {
        _map = flipY(_map!);
      }
      await _dev.putMap(_map!, _mode!.id);
      _dev.runTest(_stage == _Stage.verifyX ? TestKind.leftRight : TestKind.bottomTop);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Исправил. Посмотрите ещё раз.')));
        setState(() {});
      }
      return;
    }
    if (_stage == _Stage.verifyX) {
      await _verify(_Stage.verifyY);
    } else {
      await _save();
    }
  }

  Future<void> _save() async {
    setState(() => _stage = _Stage.saving);
    final ok = await _dev.saveMap(_mode!.id, aspect: _aspect);
    await _dev.calEnd();
    if (!mounted) return;
    setState(() {
      _stage = ok ? _Stage.done : _Stage.error;
      if (!ok) _error = 'Гирлянда не подтвердила сохранение';
    });
  }

  Future<bool> _onWillLeave() async {
    if (_stage == _Stage.mode || _stage == _Stage.done || _stage == _Stage.error) return true;
    return confirm(context, 'Прервать калибровку?', 'Снятые ракурсы пропадут, у гирлянды останется прежняя карта.', ok: 'Прервать');
  }

  // ------------------------------------------------------------ UI
  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _onWillLeave() && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(_mode == null ? 'Калибровка' : _mode!.title)),
        body: SafeArea(child: _body()),
      ),
    );
  }

  Widget _body() => switch (_stage) {
        _Stage.mode => _modeStage(),
        _Stage.aim || _Stage.preparing || _Stage.capturing => _aimStage(),
        _Stage.contour => _contourStage(),
        _Stage.review => _reviewStage(),
        _Stage.processing => const _Busy('Собираю карту…', 'Вычисляю положение ламп и передаю карту в гирлянду.'),
        _Stage.result => _resultStage(),
        _Stage.verifyX || _Stage.verifyY => _verifyStage(),
        _Stage.saving => const _Busy('Сохраняю…', ''),
        _Stage.done => _doneStage(),
        _Stage.error => ListView(children: [
            HelpCard(icon: Icons.error_outline, title: 'Не получилось', lines: [_error ?? 'Неизвестная ошибка', 'Попробуйте ещё раз. Прежняя карта гирлянды не изменилась.']),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(onPressed: () => setState(() => _stage = _Stage.mode), child: const Text('Начать заново')),
            ),
          ]),
      };

  Widget _modeStage() {
    return ListView(children: [
      const Padding(
        padding: EdgeInsets.all(16),
        child: Text('Где стоит ёлка?', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
      ),
      for (final m in calibModes)
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: ListTile(
            contentPadding: const EdgeInsets.all(12),
            leading: TopViewDiagramMini(angles: m.angles),
            title: Text(m.title),
            subtitle: Text('${m.subtitle}\nСнимков: ${m.angles.length}'),
            isThreeLine: true,
            onTap: () => _chooseMode(m),
          ),
        ),
      const HelpCard(icon: Icons.tips_and_updates, title: 'Перед началом', lines: calibTips),
      const SectionTitle('Яркость лампочек при съёмке'),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: SegmentedButton<int>(
          segments: [for (var i = 0; i < 3; i++) ButtonSegment(value: i, label: Text(_brightNames[i]))],
          selected: {_brightIdx},
          onSelectionChanged: (s) => setState(() => _brightIdx = s.first),
        ),
      ),
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Text('«Тусклая» - если лампочки на снимке сливаются в пятна. «Яркая» - если комнату не удаётся затемнить.'),
      ),
      const SectionTitle('Скорость съёмки'),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('Быстро'), icon: Icon(Icons.bolt)),
            ButtonSegment(value: false, label: Text('Наглядно'), icon: Icon(Icons.visibility)),
          ],
          selected: {_fast},
          onSelectionChanged: (v) => setState(() => _fast = v.first),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Text(_fast
            ? 'Каждая лампа - сразу, как только её увидит камера (обычно 0,1-0,2 с; спрятанные - 0,33 с). '
                'Один ракурс - около ${(_ledCount * 0.2 / 60).ceil()} мин.'
            : 'По 0,5 с на лампу: глазом видно, какая горит и где нашлась. '
                'Один ракурс - около ${(_ledCount * 0.5 / 60).toStringAsFixed(1)} мин. Выберите, если «Быстро» находит точки со сдвигом.'),
      ),
    ]);
  }

  Widget _aimStage() {
    final m = _mode!;
    final capturing = _stage == _Stage.capturing || _stage == _Stage.preparing;
    final cap = _capture;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (m.angles.length > 1) TopViewDiagram(angles: m.angles, current: _view),
          if (m.angles.length > 1) const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Снимок ${_view + 1} из ${m.angles.length}: ${m.viewTitles[_view]}', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(capturing ? 'Не двигайте телефон и не заслоняйте ёлку, пока идёт съёмка.' : m.viewHints[_view]),
              if (!capturing)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Гирлянда горит белым, чтобы камера навела фокус. Если лампочки на экране размыты - нажмите на ёлку.',
                      style: TextStyle(color: Theme.of(context).colorScheme.outline)),
                ),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 8),
      Expanded(child: _preview()),
      if (capturing && cap != null)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            ValueListenableBuilder<double>(valueListenable: cap.progress, builder: (_, v, _) => LinearProgressIndicator(value: v)),
            const SizedBox(height: 8),
            ValueListenableBuilder<String>(valueListenable: cap.status, builder: (_, v, _) => Text(v)),
            TextButton(onPressed: cap.cancel, child: const Text('Остановить')),
          ]),
        )
      else
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            if (_cams.length > 1)
              IconButton.outlined(
                tooltip: 'Другая камера',
                onPressed: () {
                  _camIdx = (_camIdx + 1) % _cams.length;
                  _startCam();
                },
                icon: const Icon(Icons.cameraswitch),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                onPressed: _src == null ? null : _shoot,
                icon: const Icon(Icons.camera),
                label: Text('Снять: ${m.viewTitles[_view]}'),
              ),
            ),
          ]),
        ),
    ]);
  }

  Widget _preview() {
    if (_camError != null) {
      return ListView(children: [
        HelpCard(icon: Icons.no_photography, title: 'Камера', lines: [_camError!]),
        Center(child: OutlinedButton(onPressed: _openCamera, child: const Text('Попробовать снова'))),
      ]);
    }
    final s = _src;
    if (s == null || !s.controller.value.isInitialized) return const Center(child: CircularProgressIndicator());
    return Center(
      child: Stack(alignment: Alignment.center, children: [
        Builder(
          builder: (ctx) => GestureDetector(
            onTapUp: (d) {
              final rb = ctx.findRenderObject() as RenderBox?; // реальный размер превью
              if (rb != null && rb.hasSize) _tapFocus(d.localPosition, rb.size);
            },
            child: CameraPreview(s.controller),
          ),
        ),
        if (_focusMark != null)
          Positioned(
            left: _focusMark!.dx - 28,
            top: _focusMark!.dy - 28,
            child: IgnorePointer(
              child: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.amber, width: 2)),
              ),
            ),
          ),
        // рамка: ёлка должна быть внутри
        // найденные лампы поверх камеры: зелёные точки, текущая - жёлтый кружок
        if (_capture != null)
          Positioned.fill(
            child: IgnorePointer(
              child: ValueListenableBuilder<List<Offset>>(
                valueListenable: _capture!.found,
                builder: (_, found, _) => ValueListenableBuilder<Offset?>(
                  valueListenable: _capture!.current,
                  builder: (_, cur, _) => CustomPaint(painter: _LivePainter(found, cur, _stage == _Stage.capturing ? _quad : null)),
                ),
              ),
            ),
          ),
        Positioned.fill(
          child: IgnorePointer(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: DecoratedBox(
                decoration: BoxDecoration(border: Border.all(color: Colors.white70, width: 2), borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ),
        const Positioned(
          bottom: 26,
          child: DecoratedBox(
            decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.all(Radius.circular(8))),
            child: Padding(padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4), child: Text('Вся ёлка - внутри рамки', style: TextStyle(color: Colors.white))),
          ),
        ),
      ]),
    );
  }

  Widget _contourStage() {
    final p = _prep;
    final img = _contourImage;
    if (p == null || img == null) return const _Busy('Готовлю…', '');
    return ListView(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Text(
          p.autoQuad
              ? 'Ёлка найдена. Лампочки ищутся только внутри рамки - блики на полу и стенах не помешают. '
                  'Если рамка обрезает ёлку или захватывает отражения - поправьте углы: ведите пальцем в любом месте снимка, '
                  'двигается ближайший угол, а лупа показывает, куда он встаёт.'
              : 'Ёлку по миганию разглядеть не удалось - лампочки будут искаться по всему кадру. '
                  'Можно обвести ёлку вручную: ведите пальцем в любом месте снимка - двигается ближайший угол.',
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
        child: _QuadEditor(image: img, quad: _quad, onChanged: (q) => setState(() => _quad = q)),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(spacing: 8, children: [
          if (p.autoQuad)
            OutlinedButton.icon(
              onPressed: () => setState(() => _quad = p.quad),
              icon: const Icon(Icons.auto_fix_high),
              label: const Text('Как было'),
            ),
          OutlinedButton.icon(
            onPressed: () => setState(() => _quad = fullFrame),
            icon: const Icon(Icons.crop_free),
            label: const Text('Весь кадр'),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Text('Телефон не двигайте - рамка привязана к кадру.', style: TextStyle(color: Theme.of(context).colorScheme.outline)),
      ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Expanded(child: OutlinedButton(onPressed: _backToAim, child: const Text('Назад'))),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton.icon(
              onPressed: _capturePoints,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Начать съёмку'),
            ),
          ),
        ]),
      ),
    ]);
  }

  Widget _reviewStage() {
    final r = _results[_view]!;
    final m = _mode!;
    final share = r.found / math.max(1, _ledCount);
    // сколько примерно должно быть видно с одной стороны
    final expect = m.angles.length == 1 ? 0.8 : 0.35;
    final weak = share < expect * 0.5;
    return ListView(children: [
      if (_reviewImage != null)
        Padding(
          padding: const EdgeInsets.all(16),
          child: AspectRatio(
            aspectRatio: r.preview.w / r.preview.h,
            child: CustomPaint(painter: _SpotsPainter(_reviewImage!, r.pts, _ledCount, r.quad)),
          ),
        ),
      ListTile(
        leading: Icon(weak ? Icons.warning_amber : Icons.check_circle, color: weak ? Colors.orange : Colors.green),
        title: Text('Найдено лампочек: ${r.found} из $_ledCount'),
        subtitle: Text('Кадров: ${r.frames}, время: ${r.time.inSeconds} с'),
      ),
      if (weak)
        const HelpCard(
          icon: Icons.warning_amber,
          title: 'Найдено мало',
          lines: [
            'Проверьте, что вся ёлка в кадре и в комнате темно.',
            'Если на снимке лампочки - большие пятна, выберите яркость «Тусклая»; если едва видны - «Яркая».',
            'Если телефон сдвинулся во время съёмки - переснимите.',
          ],
        )
      else
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(m.angles.length > 1
              ? 'С одной стороны видна только часть гирлянды - это нормально. Остальные найдутся с других ракурсов.'
              : 'Лампочки, которых не видно (за ветками), достроятся по соседям.'),
        ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () async {
                setState(() => _stage = _Stage.aim);
                if (_src == null) await _openCamera();
                await _lightForAiming();
              },
              child: const Text('Переснять'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton(
              onPressed: _nextView,
              child: Text(_view + 1 < m.angles.length ? 'Дальше' : 'Собрать карту'),
            ),
          ),
        ]),
      ),
    ]);
  }

  Widget _resultStage() {
    final m = _mode!;
    final is3d = m.angles.length > 1;
    return ListView(children: [
      Padding(padding: const EdgeInsets.all(8), child: TreeView(map: _map!, is3d: is3d)),
      const Center(child: Text('Цвет - номер в цепочке. Крутите пальцем.')),
      ListTile(
        leading: const Icon(Icons.check_circle, color: Colors.green),
        title: Text('Найдено ${_ledCount - _missing} из $_ledCount'),
        subtitle: Text([
          _missing > 0 ? 'Остальные ($_missing) не видны ни с одного ракурса - их место достроено по соседям.' : 'Все лампочки на месте.',
          if (_rejected > 0) 'Не сошлись с соседями по цепочке и поправлены: $_rejected.',
        ].join(' ')),
      ),
      const HelpCard(
        icon: Icons.visibility,
        title: 'Осталась короткая проверка',
        lines: ['Гирлянда покажет бегущую полосу, а вы скажете, в ту ли сторону она бежит. Так исправляются зеркальные камеры и перевёрнутые снимки.'],
      ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: FilledButton(onPressed: () => _verify(_Stage.verifyX), child: const Text('Проверить')),
      ),
    ]);
  }

  Widget _verifyStage() {
    final x = _stage == _Stage.verifyX;
    return ListView(children: [
      Padding(
        padding: const EdgeInsets.all(24),
        child: Icon(x ? Icons.arrow_forward : Icons.arrow_upward, size: 96, color: Theme.of(context).colorScheme.primary),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Text(
          x
              ? 'Встаньте перед ёлкой (там, где делали первый снимок). Светлая полоса бежит СЛЕВА НАПРАВО?'
              : 'А теперь: полоса поднимается СНИЗУ ВВЕРХ?',
          style: Theme.of(context).textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
      ),
      Padding(
        padding: const EdgeInsets.all(24),
        child: Row(children: [
          Expanded(child: OutlinedButton(onPressed: () => _answer(false), child: Text(x ? 'Нет, справа налево' : 'Нет, сверху вниз'))),
          const SizedBox(width: 12),
          Expanded(child: FilledButton(onPressed: () => _answer(true), child: const Text('Да'))),
        ]),
      ),
      Center(
        child: TextButton.icon(
          onPressed: () => _dev.runTest(x ? TestKind.leftRight : TestKind.bottomTop),
          icon: const Icon(Icons.replay),
          label: const Text('Показать ещё раз'),
        ),
      ),
    ]);
  }

  Widget _doneStage() {
    return ListView(children: [
      const Padding(padding: EdgeInsets.all(24), child: Icon(Icons.celebration, size: 96, color: Colors.amber)),
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 24),
        child: Text('Карта сохранена в гирлянде!', style: TextStyle(fontSize: 22), textAlign: TextAlign.center),
      ),
      const Padding(
        padding: EdgeInsets.all(24),
        child: Text('Попробуйте эффекты «Огонь», «Радуга вверх» и «Спираль» - теперь они рисуются по настоящей форме ёлки. '
            'Если ёлку передвинете или перевесите гирлянду - откалибруйте заново.', textAlign: TextAlign.center),
      ),
      Padding(
        padding: const EdgeInsets.all(24),
        child: FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Готово')),
      ),
    ]);
  }
}

class _Busy extends StatelessWidget {
  final String title, text;
  const _Busy(this.title, this.text);
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 24),
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(text, textAlign: TextAlign.center),
          ]),
        ),
      );
}

/// Маленькая схема для списка режимов.
class TopViewDiagramMini extends StatelessWidget {
  final List<double> angles;
  const TopViewDiagramMini({super.key, required this.angles});
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 56,
        height: 56,
        child: FittedBox(child: TopViewDiagram(angles: angles, current: -1)),
      );
}

/// Точки поверх камеры во время съёмки (координаты - доли кадра).
class _LivePainter extends CustomPainter {
  final List<Offset> found;
  final Offset? current;
  final List<Pt>? quad;
  _LivePainter(this.found, this.current, this.quad);

  @override
  void paint(Canvas canvas, Size size) {
    final q = quad;
    if (q != null && !identical(q, fullFrame)) _drawQuad(canvas, size, q, Colors.white54);
    final dot = Paint()..color = Colors.greenAccent.withValues(alpha: 0.8);
    for (final p in found) {
      canvas.drawCircle(Offset(p.dx * size.width, p.dy * size.height), 2.5, dot);
    }
    final c = current;
    if (c != null) {
      canvas.drawCircle(
          Offset(c.dx * size.width, c.dy * size.height),
          12,
          Paint()
            ..color = Colors.amber
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3);
    }
  }

  @override
  bool shouldRepaint(_LivePainter old) => old.found.length != found.length || old.current != current || old.quad != quad;
}

/// Кадр с найденными точками.
class _SpotsPainter extends CustomPainter {
  final ui.Image image;
  final Map<int, Spot> pts;
  final int n;
  final List<Pt> quad;
  _SpotsPainter(this.image, this.pts, this.n, this.quad);

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / image.width, sy = size.height / image.height;
    canvas.drawImageRect(image, Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()), Offset.zero & size, Paint());
    if (!identical(quad, fullFrame)) _drawQuad(canvas, size, quad, Colors.white70);
    pts.forEach((i, s) {
      final color = HSVColor.fromAHSV(1, 360.0 * i / math.max(1, n), 0.9, 1).toColor();
      canvas.drawCircle(Offset(s.x * sx, s.y * sy), 4, Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2);
    });
  }

  @override
  bool shouldRepaint(_SpotsPainter old) => old.image != image || old.pts != pts;
}

void _drawQuad(Canvas canvas, Size size, List<Pt> q, Color color) {
  final path = Path()..addPolygon([for (final p in q) Offset(p.x * size.width, p.y * size.height)], true);
  canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2);
}

/// Снимок ёлки с контуром. Касание в любом месте берёт ближайший угол, и он
/// сдвигается вместе с пальцем (не прыгает под палец), пока тянете - сверху лупа.
/// Снаружи контура - затемнено.
class _QuadEditor extends StatefulWidget {
  final ui.Image image;
  final List<Pt> quad;
  final ValueChanged<List<Pt>> onChanged;
  const _QuadEditor({required this.image, required this.quad, required this.onChanged});
  @override
  State<_QuadEditor> createState() => _QuadEditorState();
}

class _QuadEditorState extends State<_QuadEditor> {
  int? _drag;
  Offset _finger0 = Offset.zero; // где коснулись
  Pt _corner0 = const Pt(0, 0); // где был угол в этот момент

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: widget.image.width / widget.image.height,
      child: LayoutBuilder(builder: (ctx, c) {
        final size = Size(c.maxWidth, c.maxHeight);
        return GestureDetector(
          onPanStart: (d) {
            // ближайший угол - всегда, без порога: промахнуться нельзя
            var best = 0;
            var bestD = double.infinity;
            for (var k = 0; k < widget.quad.length; k++) {
              final p = widget.quad[k];
              final dd = (Offset(p.x * size.width, p.y * size.height) - d.localPosition).distance;
              if (dd < bestD) {
                bestD = dd;
                best = k;
              }
            }
            HapticFeedback.selectionClick();
            setState(() {
              _drag = best;
              _finger0 = d.localPosition;
              _corner0 = widget.quad[best];
            });
          },
          onPanUpdate: (d) {
            final k = _drag;
            if (k == null) return;
            final delta = d.localPosition - _finger0;
            final q = List.of(widget.quad);
            q[k] = Pt((_corner0.x + delta.dx / size.width).clamp(0.0, 1.0), (_corner0.y + delta.dy / size.height).clamp(0.0, 1.0));
            widget.onChanged(q);
          },
          onPanEnd: (_) => setState(() => _drag = null),
          onPanCancel: () => setState(() => _drag = null),
          child: CustomPaint(size: size, painter: _QuadPainter(widget.image, widget.quad, _drag)),
        );
      }),
    );
  }
}

class _QuadPainter extends CustomPainter {
  final ui.Image image;
  final List<Pt> quad;
  final int? active;
  _QuadPainter(this.image, this.quad, this.active);

  static const double handle = 22; // радиус кружка на углу
  static const double loupeR = 64; // радиус лупы
  static const double zoom = 2.5;

  @override
  void paint(Canvas canvas, Size size) {
    final src = Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    canvas.drawImageRect(image, src, Offset.zero & size, Paint());
    final pts = [for (final p in quad) Offset(p.x * size.width, p.y * size.height)];
    final shade = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addPolygon(pts, true);
    canvas.drawPath(shade, Paint()..color = Colors.black.withValues(alpha: 0.55));
    canvas.drawPath(
        Path()..addPolygon(pts, true),
        Paint()
          ..color = Colors.amber
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
    for (var k = 0; k < pts.length; k++) {
      final r = k == active ? handle + 4 : handle;
      canvas.drawCircle(pts[k], r, Paint()..color = Colors.amber.withValues(alpha: k == active ? 0.5 : 0.3));
      canvas.drawCircle(
          pts[k],
          r,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3);
      canvas.drawCircle(pts[k], 3, Paint()..color = Colors.white);
    }
    final a = active;
    if (a != null) _loupe(canvas, size, pts, a);
  }

  /// Лупа в верхнем углу с противоположной стороны: кусок снимка вокруг угла, увеличенный.
  void _loupe(Canvas canvas, Size size, List<Offset> pts, int a) {
    final p = pts[a];
    final center = Offset(p.dx < size.width / 2 ? size.width - loupeR - 8 : loupeR + 8, loupeR + 8);
    final circle = Rect.fromCircle(center: center, radius: loupeR);
    final sx = image.width / size.width, sy = image.height / size.height;
    const half = loupeR / zoom; // половина показываемого куска, в точках экрана
    final from = Rect.fromLTRB((p.dx - half) * sx, (p.dy - half) * sy, (p.dx + half) * sx, (p.dy + half) * sy);
    canvas.save();
    canvas.clipPath(Path()..addOval(circle));
    canvas.drawRect(circle, Paint()..color = Colors.black);
    canvas.drawImageRect(image, from, circle, Paint()..filterQuality = FilterQuality.medium);
    // стороны рамки, сходящиеся в этом углу
    Offset map(Offset q) => center + (q - p) * zoom;
    final line = Paint()
      ..color = Colors.amber
      ..strokeWidth = 2;
    canvas.drawLine(map(pts[(a + pts.length - 1) % pts.length]), center, line);
    canvas.drawLine(map(pts[(a + 1) % pts.length]), center, line);
    canvas.restore();
    final cross = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.5;
    canvas.drawLine(center - const Offset(12, 0), center + const Offset(12, 0), cross);
    canvas.drawLine(center - const Offset(0, 12), center + const Offset(0, 12), cross);
    canvas.drawCircle(
        center,
        loupeR,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3);
  }

  @override
  bool shouldRepaint(_QuadPainter old) => old.image != image || old.quad != quad || old.active != active;
}
