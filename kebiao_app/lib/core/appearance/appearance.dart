/// 外观 mod（`appearance v1`）：用 JSON 声明背景图/动图、主题色、深浅色、卡片样式
///
/// 和「导入规则」是**两套并列的插件**，因为安全边界不同：
/// - 导入规则：改变"外部表格怎么读进来"，产出仍然是内核固定的标准行
/// - 外观 mod：改变"界面长什么样"，**只影响渲染**，一个字节都不碰课表数据
///
/// 共同点：都是纯数据、都无 I/O 原语、超限一律拒绝、装错可一键恢复默认。
///
/// 图片以 data URL（`data:image/png;base64,...`）内联在 JSON 里：
/// Android 要读相册得走 SAF + 新增 Kotlin 代码，第一版先用内联，
/// 用户在任意图片工具里转成 base64 就能贴进来；GIF/WebP 动图 Flutter 内置就能播。
library;

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Color;

import '../validate/issues.dart';

/// 支持的 schema 版本
const int kAppearanceSchemaVersion = 1;

/// 整个 JSON 的上限（含 base64 图片）
const int kMaxAppearanceJsonBytes = 6 * 1024 * 1024;

/// 解码后图片的上限
const int kMaxAppearanceImageBytes = 3 * 1024 * 1024;

/// 深浅色
enum AppearanceMode { system, light, dark }

/// 背景图的填充方式
enum AppearanceFit { cover, contain, fill }

/// 一套外观
class Appearance {
  final String id;
  final String title;

  /// 主题种子色（null = 用内置蓝）
  final int? seed;

  final AppearanceMode mode;

  /// 背景图字节（null = 没有自定义背景）
  final Uint8List? image;
  final AppearanceFit fit;

  /// 背景图透明度 0..1
  final double imageOpacity;

  /// 背景上再压一层的暗色 0..1（图太亮时保证文字可读）
  final double dim;

  /// 课程卡片圆角
  final double cardRadius;

  /// 课程卡片不透明度（<1 时能透出背景）
  final double cardOpacity;

  // ---- 网格几何（默认值 = 历史常量，不改外观时完全一样）----

  /// 星期列宽（每列）
  final double colWidth;

  /// 左侧节次列宽
  final double leftColWidth;

  /// 表头（周几/日期）高度
  final double headerHeight;

  /// 网格线颜色（含 alpha，默认灰 15%）
  final int lineColor;

  // ---- 字号（默认值 = 历史值）----

  /// 表头「周几」字号
  final double dayNameSize;

  /// 表头「日期」字号
  final double dayDateSize;

  const Appearance({
    this.id = 'default',
    this.title = '默认外观',
    this.seed,
    this.mode = AppearanceMode.system,
    this.image,
    this.fit = AppearanceFit.cover,
    this.imageOpacity = 1.0,
    this.dim = 0.0,
    this.cardRadius = 6,
    this.cardOpacity = 1.0,
    this.colWidth = kDefaultColWidth,
    this.leftColWidth = kDefaultLeftColWidth,
    this.headerHeight = kDefaultHeaderHeight,
    this.lineColor = kDefaultLineColor,
    this.dayNameSize = kDefaultDayNameSize,
    this.dayDateSize = kDefaultDayDateSize,
  });

  /// 默认外观（没有装 mod 时）——这些数字就是历史上的写死值
  static const Appearance fallback = Appearance();

  /// 历史常量（写在这里是为了"默认值只有一个出处"）
  static const double kDefaultColWidth = 44;
  static const double kDefaultLeftColWidth = 40;
  static const double kDefaultHeaderHeight = 38;

  /// 灰 15%（0x26 = 38/255）
  static const int kDefaultLineColor = 0x26AAAAAA;

  static const double kDefaultDayNameSize = 12.0;
  static const double kDefaultDayDateSize = 10.0;

  bool get hasBackground => image != null;

  /// 主题种子色，缺省用内置蓝
  static const int kBuiltinSeed = 0xFF3F6FD8;

  int get resolvedSeed => seed ?? kBuiltinSeed;

  /// 网格线颜色（带 alpha）
  Color get gridLineColor => Color(lineColor);

  Map<String, Object?> toDebugMap() => {
        'id': id,
        'title': title,
        'seed': seed,
        'mode': mode.name,
        'imageBytes': image?.length ?? 0,
        'fit': fit.name,
        'imageOpacity': imageOpacity,
        'dim': dim,
        'cardRadius': cardRadius,
        'cardOpacity': cardOpacity,
        'colWidth': colWidth,
        'leftColWidth': leftColWidth,
        'headerHeight': headerHeight,
        'lineColor': lineColor,
        'dayNameSize': dayNameSize,
        'dayDateSize': dayDateSize,
      };
}

class AppearanceParseResult {
  final Appearance? value;
  final List<Issue> issues;

  const AppearanceParseResult(this.value, this.issues);

  bool get ok => value != null && issues.isEmpty;
}

/// 允许的图片 mime（都是 Flutter 内置能解码的；gif/webp 会动）
const List<String> kAppearanceImageMimes = [
  'image/png',
  'image/jpeg',
  'image/webp',
  'image/gif',
];

final RegExp _dataUrlRe =
    RegExp(r'^data:(image/[a-zA-Z0-9.+-]+);base64,([A-Za-z0-9+/=\s]+)$');

/// 解析一份外观 mod；任何不合法都返回带 [Issue] 的失败结果（绝不抛异常）
AppearanceParseResult parseAppearance(String json) {
  final issues = <Issue>[];

  void bad(String message, {String field = '', String hint = ''}) {
    issues.add(Issue(message, field: field, hint: hint));
  }

  if (json.trim().isEmpty) {
    bad('外观文件是空的');
    return AppearanceParseResult(null, issues);
  }
  if (utf8.encode(json).length > kMaxAppearanceJsonBytes) {
    bad('外观文件太大（上限 ${kMaxAppearanceJsonBytes ~/ (1024 * 1024)}MB，图片请先压缩）');
    return AppearanceParseResult(null, issues);
  }

  Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException catch (e) {
    bad('不是合法 JSON：${e.message}', hint: '检查引号/逗号/括号');
    return AppearanceParseResult(null, issues);
  }
  if (decoded is! Map<String, dynamic>) {
    bad('顶层必须是对象 { }');
    return AppearanceParseResult(null, issues);
  }

  void unknownKeys(Map<String, dynamic> m, Set<String> allowed, String path) {
    for (final k in m.keys) {
      if (!allowed.contains(k)) bad('未知键「$k」', field: path, hint: '可用：${allowed.join(' / ')}');
    }
  }

  unknownKeys(
      decoded,
      const {'schema', 'id', 'title', 'theme', 'background', 'card', 'grid', 'text'},
      '');

  final schema = decoded['schema'];
  if (schema != kAppearanceSchemaVersion) {
    bad('不支持的版本 $schema（当前支持 $kAppearanceSchemaVersion）', field: '/schema',
        hint: '把 schema 改成 $kAppearanceSchemaVersion');
  }

  String str(Object? v, String name, {String dflt = ''}) {
    if (v == null) return dflt;
    if (v is String) return v;
    bad('「$name」必须是字符串', field: '/$name');
    return dflt;
  }

  double num01(Object? v, String name, {required double min, required double max, required double dflt}) {
    if (v == null) return dflt;
    if (v is num && v >= min && v <= max) return v.toDouble();
    bad('「$name」应在 $min~$max 之间', field: '/$name', hint: '例如 $dflt');
    return dflt;
  }

  final id = str(decoded['id'], 'id', dflt: 'mod');
  final title = str(decoded['title'], 'title', dflt: id);

  // theme
  int? seed;
  var mode = AppearanceMode.system;
  final theme = decoded['theme'];
  if (theme != null) {
    if (theme is! Map<String, dynamic>) {
      bad('theme 必须是对象', field: '/theme');
    } else {
      unknownKeys(theme, const {'seed', 'mode'}, '/theme');
      final seedRaw = theme['seed'];
      if (seedRaw != null) {
        if (seedRaw is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(seedRaw)) {
          seed = 0xFF000000 | int.parse(seedRaw.substring(1), radix: 16);
        } else {
          bad('主题色「$seedRaw」无效', field: '/theme/seed', hint: '应为 #RRGGBB，例如 #0EA5E9');
        }
      }
      final modeRaw = theme['mode'];
      if (modeRaw != null) {
        final m = switch ('$modeRaw') {
          'system' => AppearanceMode.system,
          'light' => AppearanceMode.light,
          'dark' => AppearanceMode.dark,
          _ => null,
        };
        if (m == null) {
          bad('深浅色「$modeRaw」无效', field: '/theme/mode', hint: 'system / light / dark');
        } else {
          mode = m;
        }
      }
    }
  }

  // background
  Uint8List? image;
  var fit = AppearanceFit.cover;
  var imageOpacity = 1.0;
  var dim = 0.0;
  final bg = decoded['background'];
  if (bg != null) {
    if (bg is! Map<String, dynamic>) {
      bad('background 必须是对象', field: '/background');
    } else {
      unknownKeys(bg, const {'image', 'fit', 'opacity', 'dim'}, '/background');
      final raw = bg['image'];
      if (raw != null) {
        if (raw is! String) {
          bad('background.image 必须是 data URL 字符串', field: '/background/image');
        } else {
          final m = _dataUrlRe.firstMatch(raw.trim());
          if (m == null) {
            bad('背景图必须是 data:image/...;base64,... 形式', field: '/background/image',
                hint: '支持 ${kAppearanceImageMimes.join(' / ')}');
          } else if (!kAppearanceImageMimes.contains(m.group(1))) {
            bad('不支持的图片类型 ${m.group(1)}', field: '/background/image',
                hint: '支持 ${kAppearanceImageMimes.join(' / ')}');
          } else {
            try {
              final bytes = base64Decode(m.group(2)!.replaceAll(RegExp(r'\s'), ''));
              if (bytes.isEmpty) {
                bad('背景图内容为空', field: '/background/image');
              } else if (bytes.length > kMaxAppearanceImageBytes) {
                bad(
                  '背景图太大（${(bytes.length / 1048576).toStringAsFixed(1)}MB > '
                  '${kMaxAppearanceImageBytes ~/ (1024 * 1024)}MB）',
                  field: '/background/image',
                  hint: '动图更容易超限，先压缩或缩小分辨率',
                );
              } else {
                image = bytes;
              }
            } on FormatException {
              bad('背景图 base64 解码失败', field: '/background/image', hint: '确认只贴了 base64 部分');
            }
          }
        }
      }
      final fitRaw = bg['fit'];
      if (fitRaw != null) {
        final f = switch ('$fitRaw') {
          'cover' => AppearanceFit.cover,
          'contain' => AppearanceFit.contain,
          'fill' => AppearanceFit.fill,
          _ => null,
        };
        if (f == null) {
          bad('填充方式「$fitRaw」无效', field: '/background/fit', hint: 'cover / contain / fill');
        } else {
          fit = f;
        }
      }
      imageOpacity = num01(bg['opacity'], 'background.opacity', min: 0, max: 1, dflt: 1);
      dim = num01(bg['dim'], 'background.dim', min: 0, max: 1, dflt: 0);
    }
  }

  // card
  var cardRadius = 6.0;
  var cardOpacity = 1.0;
  final card = decoded['card'];
  if (card != null) {
    if (card is! Map<String, dynamic>) {
      bad('card 必须是对象', field: '/card');
    } else {
      unknownKeys(card, const {'radius', 'opacity'}, '/card');
      cardRadius = num01(card['radius'], 'card.radius', min: 0, max: 24, dflt: 6);
      cardOpacity = num01(card['opacity'], 'card.opacity', min: 0.4, max: 1, dflt: 1);
    }
  }

  // grid（网格几何 + 网格线颜色）
  var colWidth = Appearance.kDefaultColWidth;
  var leftColWidth = Appearance.kDefaultLeftColWidth;
  var headerHeight = Appearance.kDefaultHeaderHeight;
  var lineColor = Appearance.kDefaultLineColor;
  final grid = decoded['grid'];
  if (grid != null) {
    if (grid is! Map<String, dynamic>) {
      bad('grid 必须是对象', field: '/grid');
    } else {
      unknownKeys(
          grid, const {'colWidth', 'leftColWidth', 'headerHeight', 'lineColor'}, '/grid');
      colWidth = num01(grid['colWidth'], 'grid.colWidth',
          min: 32, max: 90, dflt: Appearance.kDefaultColWidth);
      leftColWidth = num01(grid['leftColWidth'], 'grid.leftColWidth',
          min: 26, max: 90, dflt: Appearance.kDefaultLeftColWidth);
      headerHeight = num01(grid['headerHeight'], 'grid.headerHeight',
          min: 24, max: 64, dflt: Appearance.kDefaultHeaderHeight);
      final lc = grid['lineColor'];
      if (lc != null) {
        final parsed = _parseColor(lc);
        if (parsed == null) {
          bad('网格线颜色「$lc」无效', field: '/grid/lineColor',
              hint: '用 #RRGGBB（不透明）或 #AARRGGBB（带透明度），例如 #26AAAAAA = 灰 15%');
        } else {
          lineColor = parsed;
        }
      }
    }
  }

  // text（字号）
  var dayNameSize = Appearance.kDefaultDayNameSize;
  var dayDateSize = Appearance.kDefaultDayDateSize;
  final text = decoded['text'];
  if (text != null) {
    if (text is! Map<String, dynamic>) {
      bad('text 必须是对象', field: '/text');
    } else {
      unknownKeys(text, const {'dayName', 'dayDate'}, '/text');
      dayNameSize = num01(text['dayName'], 'text.dayName',
          min: 9, max: 16, dflt: Appearance.kDefaultDayNameSize);
      dayDateSize = num01(text['dayDate'], 'text.dayDate',
          min: 8, max: 14, dflt: Appearance.kDefaultDayDateSize);
    }
  }

  // 跨字段约束：表头高度必须装得下两行字（否则渲染时文字会被裁掉/溢出）
  final needed = dayNameSize + dayDateSize + 4;
  if (headerHeight < needed) {
    bad(
      '表头高度 ${headerHeight.toStringAsFixed(0)} 装不下两行字号'
      '（${dayNameSize.toStringAsFixed(0)} + ${dayDateSize.toStringAsFixed(0)}，'
      '至少需要 ${needed.toStringAsFixed(0)}）',
      field: '/grid/headerHeight',
      hint: '把 headerHeight 调大，或把 text.dayName / text.dayDate 调小',
    );
  }

  if (issues.isNotEmpty) return AppearanceParseResult(null, issues);

  return AppearanceParseResult(
    Appearance(
      id: id,
      title: title,
      seed: seed,
      mode: mode,
      image: image,
      fit: fit,
      imageOpacity: imageOpacity,
      dim: dim,
      cardRadius: cardRadius,
      cardOpacity: cardOpacity,
      colWidth: colWidth,
      leftColWidth: leftColWidth,
      headerHeight: headerHeight,
      lineColor: lineColor,
      dayNameSize: dayNameSize,
      dayDateSize: dayDateSize,
    ),
    const [],
  );
}

/// `#RRGGBB` / `#AARRGGBB` → int
int? _parseColor(Object? v) {
  if (v is! String) return null;
  final m = RegExp(r'^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').firstMatch(v.trim());
  if (m == null) return null;
  final hex = m.group(1)!;
  if (hex.length == 6) return 0xFF000000 | int.parse(hex, radix: 16);
  return int.parse(hex, radix: 16);
}

/// 给测试/文档用：构造一份最小可用的外观 JSON（背景图可省略）
String appearanceToJson(Appearance a) {
  final m = <String, Object?>{
    'schema': kAppearanceSchemaVersion,
    'id': a.id,
    'title': a.title,
    'theme': {
      if (a.seed != null)
        'seed': '#${(a.seed! & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
      'mode': a.mode.name,
    },
    'background': {
      if (a.image != null)
        'image': 'data:image/png;base64,${base64Encode(a.image!)}',
      'fit': a.fit.name,
      'opacity': a.imageOpacity,
      'dim': a.dim,
    },
    'card': {'radius': a.cardRadius, 'opacity': a.cardOpacity},
    'grid': {
      'colWidth': a.colWidth,
      'leftColWidth': a.leftColWidth,
      'headerHeight': a.headerHeight,
      'lineColor':
          '#${a.lineColor.toRadixString(16).padLeft(8, '0')}',
    },
    'text': {
      'dayName': a.dayNameSize,
      'dayDate': a.dayDateSize,
    },
  };
  return const JsonEncoder.withIndent('  ').convert(m);
}
