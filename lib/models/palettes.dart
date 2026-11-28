// Палитры - как в прошивке (palettes.h), для образцов цвета в приложении.
// Сгенерировано из palettes.h, порядок = номер палитры.
import 'package:flutter/painting.dart';

class PaletteDef {
  final String name;
  final List<(int, Color)> stops; // позиция 0..255, цвет
  const PaletteDef(this.name, this.stops);

  LinearGradient get gradient => LinearGradient(
        colors: [for (final s in stops) s.$2],
        stops: [for (final s in stops) s.$1 / 255],
      );
}

const List<PaletteDef> palettes = [
  PaletteDef('Огонь', [(0, Color(0xFF000000)), (128, Color(0xFFFF0000)), (224, Color(0xFFFFFF00)), (255, Color(0xFFFFFFFF))]),
  PaletteDef('Праздник', [(0, Color(0xFF5500AB)), (17, Color(0xFF84007C)), (34, Color(0xFFB5004B)), (51, Color(0xFFE5001B)), (68, Color(0xFFE81700)), (85, Color(0xFFB84700)), (102, Color(0xFFAB7700)), (119, Color(0xFFABAB00)), (136, Color(0xFFAB5500)), (153, Color(0xFFDD2200)), (170, Color(0xFFF2000E)), (187, Color(0xFFC2003E)), (204, Color(0xFF8F0071)), (221, Color(0xFF5F00A1)), (238, Color(0xFF2F00D0)), (255, Color(0xFF0007F9))]),
  PaletteDef('Радуга', [(0, Color(0xFFFF0000)), (17, Color(0xFFD52A00)), (34, Color(0xFFAB5500)), (51, Color(0xFFAB7F00)), (68, Color(0xFFABAB00)), (85, Color(0xFF56D500)), (102, Color(0xFF00FF00)), (119, Color(0xFF00D52A)), (136, Color(0xFF00AB55)), (153, Color(0xFF0056AA)), (170, Color(0xFF0000FF)), (187, Color(0xFF2A00D5)), (204, Color(0xFF5500AB)), (221, Color(0xFF7F0081)), (238, Color(0xFFAB0055)), (255, Color(0xFFD5002B))]),
  PaletteDef('Радуга с полосами', [(0, Color(0xFFFF0000)), (17, Color(0xFF000000)), (34, Color(0xFFAB5500)), (51, Color(0xFF000000)), (68, Color(0xFFABAB00)), (85, Color(0xFF000000)), (102, Color(0xFF00FF00)), (119, Color(0xFF000000)), (136, Color(0xFF00AB55)), (153, Color(0xFF000000)), (170, Color(0xFF0000FF)), (187, Color(0xFF000000)), (204, Color(0xFF5500AB)), (221, Color(0xFF000000)), (238, Color(0xFFAB0055)), (255, Color(0xFF000000))]),
  PaletteDef('Снегопад', [(0, Color(0xFF000006)), (120, Color(0xFF040828)), (190, Color(0xFF3C5AC8)), (235, Color(0xFFC8DCFF)), (255, Color(0xFFFFFFFF))]),
  PaletteDef('Синий-красный', [(0, Color(0xFF010004)), (8, Color(0xFF01000D)), (17, Color(0xFF01001D)), (25, Color(0xFF010034)), (33, Color(0xFF010053)), (42, Color(0xFF01007B)), (51, Color(0xFF0100AE)), (59, Color(0xFF0100EB)), (68, Color(0xFF0102FF)), (76, Color(0xFF0411FF)), (84, Color(0xFF102DFF)), (93, Color(0xFF2552FF)), (102, Color(0xFF457FFF)), (110, Color(0xFF78A8FF)), (119, Color(0xFFB6D9FF)), (127, Color(0xFFFFFFFF)), (135, Color(0xFFFFD9B8)), (144, Color(0xFFFFA87B)), (153, Color(0xFFFF7F49)), (161, Color(0xFFFF5228)), (170, Color(0xFFFF2D12)), (178, Color(0xFFFF1105)), (186, Color(0xFFFF0201)), (195, Color(0xFFEA0001)), (204, Color(0xFFAB0001)), (212, Color(0xFF780001)), (221, Color(0xFF4F0001)), (229, Color(0xFF300001)), (237, Color(0xFF1A0001)), (246, Color(0xFF0C0001)), (255, Color(0xFF040001))]),
  PaletteDef('Матрица', [(0, Color(0xFF3CFF3C)), (43, Color(0xFF001E03)), (79, Color(0xFF008C0C)), (117, Color(0xFF3CFF3C)), (147, Color(0xFF008C0C)), (186, Color(0xFF001E03)), (224, Color(0xFF008C0C)), (255, Color(0xFF001602))]),
  PaletteDef('Холодный', [(0, Color(0xFF42BAC0)), (43, Color(0xFF011647)), (79, Color(0xFF02688E)), (117, Color(0xFF42BAC0)), (147, Color(0xFF02688E)), (186, Color(0xFF011647)), (224, Color(0xFF02688E)), (255, Color(0xFF041B1C))]),
  PaletteDef('Жаркий', [(0, Color(0xFF9D1502)), (35, Color(0xFFE5F410)), (73, Color(0xFFFF2C07)), (107, Color(0xFF8E0701)), (153, Color(0xFFE5F410)), (206, Color(0xFF8E0701)), (255, Color(0xFF872400))]),
  PaletteDef('Розовый', [(0, Color(0xFFF92091)), (28, Color(0xFFD00107)), (43, Color(0xFFF90113)), (56, Color(0xFF7E980A)), (73, Color(0xFFEA1754)), (89, Color(0xFFE02D77)), (107, Color(0xFFE87F9E)), (127, Color(0xFFF40D59)), (150, Color(0xFFBC0634)), (175, Color(0xFFB1460E)), (221, Color(0xFFC20108)), (255, Color(0xFF700001))]),
  PaletteDef('Киберпанк', [(0, Color(0xFF030648)), (38, Color(0xFF0C32BC)), (109, Color(0xFFD92301)), (135, Color(0xFFF2AF0C)), (178, Color(0xFFA12057)), (255, Color(0xFF18066C))]),
  PaletteDef('Красно-белый', [(0, Color(0xFFFF0000)), (128, Color(0xFFFFFFFF)), (255, Color(0xFFFF0000))]),
];
