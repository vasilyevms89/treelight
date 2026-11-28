// Справочники: эффекты, чипы, порядок цветов, режимы карты.
// Номера должны совпадать с прошивкой (effects.ino, strip.ino).

import 'dart:math' as math;

import 'palettes.dart';

/// Как показывать масштаб.
enum ScaleKind {
  /// 0..255 плавно
  linear,

  /// 33 ступени: от 16 палитр на кадр до 1/16 палитры (радуга, вращение, спираль)
  bands,

  /// 33 ступени: от мелкой ряби до крупных пятен (облака)
  blobs,
}

class EffectType {
  final String name;
  final String hint;
  final String scaleName; // что делает "масштаб" в этом эффекте
  final ScaleKind scaleKind;
  final int speedMax; // скорость -speedMax..+speedMax (как в прошивке effects.ino)
  final bool speedSigned; // false - знак не важен, только 0..speedMax
  final bool shines3d; // заметно лучше с 3D-картой
  const EffectType(this.name, this.hint, this.scaleName,
      {this.scaleKind = ScaleKind.linear, this.speedMax = 8, this.speedSigned = true, this.shines3d = false});
}

const List<EffectType> effectTypes = [
  EffectType('Огонь', 'Языки пламени поднимаются снизу вверх (на минусе - сверху вниз)', 'Высота пламени', speedMax: 16),
  EffectType('Радуга вверх', 'Цветные полосы плывут вверх по ёлке', 'Ширина полос', scaleKind: ScaleKind.bands),
  EffectType('Вращение', 'Цвета вращаются вокруг ствола. Без 3D-карты - бегут слева направо', 'Ширина полос',
      scaleKind: ScaleKind.bands, shines3d: true),
  EffectType('Спираль', 'Винтовые полосы закручиваются вокруг ёлки', 'Шаг спирали', scaleKind: ScaleKind.bands, shines3d: true),
  EffectType('Облака', 'Медленно переливающийся объёмный узор', 'Размер облаков', scaleKind: ScaleKind.blobs, shines3d: true),
  EffectType('Сканер', 'Светлая полоса ездит вверх и вниз', 'Ширина полосы', speedMax: 16),
  EffectType('Мерцание', 'Случайные вспышки по всей ёлке', 'Плотность вспышек', speedMax: 20, speedSigned: false),
];

/// Ступень масштаба 0..32 <-> байт масштаба (прошивка: ступень = (масштаб + 4) >> 3).
int scaleToStep(int scale) => ((scale + 4) >> 3).clamp(0, 32);
int stepToScale(int step) => (step * 8).clamp(0, 255);

/// Подпись ступени: сколько палитр на кадр ("×16", "×1", "×1/16").
String bandsLabel(int step) {
  final r = math.pow(2, 4 - step / 4).toDouble();
  String f(double v) => v >= 10 ? v.round().toString() : v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1);
  return r >= 1 ? '×${f(r)}' : '×1/${f(1 / r)}';
}

int get paletteCount => palettes.length;
int get effectCount => effectTypes.length * paletteCount;

int effectIndex(int type, int palette) => type * paletteCount + palette;
int effectType(int index) => index ~/ paletteCount;
int effectPalette(int index) => index % paletteCount;
String effectName(int index) {
  final t = effectType(index), p = effectPalette(index);
  if (t >= effectTypes.length) return 'Эффект $index';
  return '${effectTypes[t].name} · ${palettes[p].name}';
}

class ChipDef {
  final String name;
  final String hint;
  const ChipDef(this.name, this.hint);
}

const List<ChipDef> chips = [
  ChipDef('WS2811 (800 кГц)', 'Гирлянды-«нити» и ленты 12 В, где один чип на 3 светодиода'),
  ChipDef('WS2812B / WS2812 / WS2815 / GS1903', 'Самые распространённые ленты 5 В и WS2815 на 12 В'),
  ChipDef('WS2813', 'Лента с резервной линией данных'),
  ChipDef('WS2811 (400 кГц)', 'Старые гирлянды WS2811, если на 800 кГц мерцают'),
  ChipDef('SK6812 (RGB)', 'Аналог WS2812B'),
  ChipDef('SK6822 / APA106', 'Гирлянды с круглыми «пиксельными» лампочками'),
  ChipDef('TM1809 / TM1804 / TM1812', ''),
  ChipDef('TM1803', ''),
  ChipDef('TM1829', ''),
  ChipDef('UCS1903 (400 кГц)', ''),
  ChipDef('UCS1903B', ''),
  ChipDef('GW6205', ''),
  ChipDef('SK6812 RGBW / WS2812 RGBW', 'С белым светодиодом. Нужна прошивка, собранная с FastLED 3.9+'),
];

const List<String> colorOrders = ['RGB', 'RBG', 'GRB', 'GBR', 'BRG', 'BGR'];

/// Режим калибровки и что пользователю делать.
class CalibMode {
  final int id; // MapMode
  final String title;
  final String subtitle;
  final List<double> angles; // азимуты камер, градусы (0 - спереди)
  final List<String> viewTitles;
  final List<String> viewHints;
  const CalibMode(this.id, this.title, this.subtitle, this.angles, this.viewTitles, this.viewHints);
}

const List<CalibMode> calibModes = [
  CalibMode(
    1,
    'Плоская гирлянда',
    'Гирлянда на окне или на стене. Один снимок спереди.',
    [0],
    ['Спереди'],
    ['Встаньте напротив гирлянды так, чтобы она целиком помещалась в рамку.'],
  ),
  CalibMode(
    2,
    'Ёлка у стены',
    'Видна только спереди. Три снимка: слева, по центру, справа - получится объём передней половины.',
    [-45, 0, 45],
    ['Слева', 'По центру', 'Справа'],
    [
      'Отойдите влево: встаньте под углом примерно 45° к ёлке (на «8 часов», если ёлка в центре циферблата, а прямо перед ней - «6 часов»). Ёлка целиком в рамке.',
      'Встаньте прямо напротив ёлки, на то же расстояние.',
      'Отойдите вправо: под углом примерно 45° с другой стороны («4 часа»). Расстояние - то же.',
    ],
  ),
  CalibMode(
    3,
    'Ёлка в центре комнаты',
    'Видна со всех сторон. Четыре снимка с четырёх сторон - полная объёмная карта.',
    [0, 90, 180, 270],
    ['Спереди', 'Справа', 'Сзади', 'Слева'],
    [
      'Встаньте перед ёлкой - это будет её «лицо». Ёлка целиком в рамке.',
      'Обойдите ёлку на четверть круга ВПРАВО (против часовой стрелки, если смотреть сверху). Теперь вы смотрите на её правый бок. Расстояние - то же. Можно вместо этого повернуть саму ёлку на четверть оборота.',
      'Ещё на четверть круга вправо - вы сзади ёлки.',
      'Ещё на четверть круга вправо - вы с левого бока. Последний снимок!',
    ],
  ),
];

/// Общие советы перед калибровкой.
const List<String> calibTips = [
  'Выключите верхний свет и другие гирлянды - чем темнее, тем точнее.',
  'Поставьте телефон на штатив, на стопку книг или прислоните к чему-нибудь: во время съёмки ракурса телефон должен стоять неподвижно.',
  'Ёлка должна целиком помещаться в рамку на экране, с небольшим запасом.',
  'Для 3D старайтесь снимать с одного расстояния и одной высоты. Точно 90° не нужно - приложение подберёт углы само.',
  'Если ваша камера показывает зеркальную картинку - ничего страшного, в конце будет проверка направления.',
];
