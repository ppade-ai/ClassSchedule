/// 交互插件 `interaction v1`：用声明式动作改变/增加交互内容
///
/// 与另外两类插件并列，但**执行边界完全不同**：
/// - 导入规则：数据 → 数据
/// - 外观 mod：数据 → 渲染参数
/// - 交互插件：数据 → **内核白名单动作**（没有代码、没有脚本）
///
/// 也就是说：插件只能"点名"内核已经实现的动作（打开详情/复制文字/提示/跳周/切页），
/// 加 `when` 条件与 `{占位符}` 文案。这样可以做到"点卡片干别的事""菜单里加一项"，
/// 但无法执行任意代码——本地数据安全的承诺不变。
library;

import 'dart:convert';

import '../expr/expr.dart';
import '../expr/template.dart';
import '../validate/issues.dart';

const int kInteractionSchemaVersion = 1;

/// 交互文件大小上限（纯声明，没道理很大）
const int kMaxInteractionJsonBytes = 256 * 1024;

/// 内核动作白名单（**唯一的执行入口**）
///
/// 前 5 个是"纯展示"动作，后 3 个是 App 原本就有的固定行为（现在也走插件）：
/// - `openEditor` → 编辑总入口（选范围）
/// - `copyWeekText` → 复制本周课程文本（格式由界面插件的 output 决定）
/// - `toggleMode` → 展望 / 实时 颜色模式切换
const Set<String> kInteractionActions = {
  'openDetail',
  'copyText',
  'toast',
  'jumpWeek',
  'switchTab',
  'openEditor',
  'copyWeekText',
  'toggleMode',
  'backToCurrentWeek',
  'openAi',
};

/// 交互可用的上下文键（同时也是 `when`/`{}` 的白名单）
const Set<String> kInteractionContextKeys = {
  'week',
  'weekday',
  'period',
  'count',
  'today',
  'totalWeeks',
  'planningMode',
  'currentWeek',
  'course.name',
  'course.teacher',
  'course.room',
  'course.color',
  'course.remark',
};

/// 允许挂动作的钩子
const Set<String> kInteractionHooks = {'card.tap', 'moreMenu'};

/// 切页动作允许的目标
const Set<String> kInteractionTabs = {'schedule', 'timetable', 'study', 'me'};

/// 一条声明式动作
class InteractionAction {
  final String verb;
  final ExprProgram? when;
  final TextTemplate? text;

  /// 附加参数（jumpWeek 的 week/delta、switchTab 的 tab）
  final Map<String, Object?> params;

  /// 菜单项的标题模板（只有 moreMenu 用）
  final TextTemplate? label;

  const InteractionAction({
    required this.verb,
    this.when,
    this.text,
    this.params = const {},
    this.label,
  });

  bool matches(Map<String, Object?> ctx) => when?.evalBool(ctx).value ?? true;

  String? renderText(Map<String, Object?> ctx) => text?.render(ctx);

  String renderLabel(Map<String, Object?> ctx) => label?.render(ctx) ?? verb;
}

class InteractionSet {
  final String id;
  final String title;

  /// 点卡片时干什么（null = 保持默认：打开详情）
  final InteractionAction? cardTap;

  /// 「更多」菜单里追加的项
  final List<InteractionAction> moreMenu;

  const InteractionSet({
    this.id = 'default',
    this.title = '默认交互',
    this.cardTap,
    this.moreMenu = const [],
  });

  static const InteractionSet none = InteractionSet();

  bool get isEmpty => cardTap == null && moreMenu.isEmpty;
}

/// 内置交互插件：**「更多」菜单现在长这样的唯一出处**
///
/// 以前这三项写死在 `timetable_page` 的 if/else 里；现在和用户插件走同一条路
/// （解析 → 校验 → 执行白名单动作），默认值逐字一致。
const String kDefaultInteractionJson = '''
{
  "schema": 1,
  "id": "interaction.default",
  "title": "默认交互",
  "hooks": {
    "card.tap": { "action": "openDetail" },
    "moreMenu": [
      { "action": "openEditor", "label": "编辑总入口" },
      { "action": "copyWeekText", "label": "复制本周课程文本" },
      { "action": "backToCurrentWeek", "label": "回到本周",
        "when": "week != currentWeek" },
      { "action": "openAi", "label": "AI 助手（实验课/整表）" },
      { "action": "toggleMode", "label": "颜色模式：展望（同课同色）",
        "when": "planningMode == true" },
      { "action": "toggleMode", "label": "颜色模式：实时（全灰+当前课高亮）",
        "when": "planningMode == false" }
    ]
  }
}
''';

/// 解析内置交互（失败即抛：启动期就该发现内置插件坏了）
InteractionSet builtinInteraction() {
  final r = parseInteractions(kDefaultInteractionJson);
  if (!r.ok) {
    throw StateError(
      '内置交互插件不合法：${r.issues.map((i) => i.message).join('; ')}',
    );
  }
  return r.value!;
}

class InteractionParseResult {
  final InteractionSet? value;
  final List<Issue> issues;

  const InteractionParseResult(this.value, this.issues);

  bool get ok => value != null && issues.isEmpty;
}

/// 解析交互插件；不合法 → 带 Issue 的失败结果（绝不抛异常）
InteractionParseResult parseInteractions(String json) {
  final issues = <Issue>[];
  void bad(String message, {String field = '', String hint = ''}) =>
      issues.add(Issue(message, field: field, hint: hint));

  if (json.trim().isEmpty) {
    bad('交互文件是空的');
    return InteractionParseResult(null, issues);
  }
  if (utf8.encode(json).length > kMaxInteractionJsonBytes) {
    bad('交互文件太大（上限 ${kMaxInteractionJsonBytes ~/ 1024}KB）');
    return InteractionParseResult(null, issues);
  }

  Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException catch (e) {
    bad('不是合法 JSON：${e.message}');
    return InteractionParseResult(null, issues);
  }
  if (decoded is! Map<String, dynamic>) {
    bad('顶层必须是对象 { }');
    return InteractionParseResult(null, issues);
  }

  void unknownKeys(Map<String, dynamic> m, Set<String> allowed, String path) {
    for (final k in m.keys) {
      if (!allowed.contains(k)) {
        bad('未知键「$k」', field: path, hint: '可用：${allowed.join(' / ')}');
      }
    }
  }

  unknownKeys(decoded, const {'schema', 'id', 'title', 'hooks'}, '');

  if (decoded['schema'] != kInteractionSchemaVersion) {
    bad('不支持的版本 ${decoded['schema']}（当前 $kInteractionSchemaVersion）',
        field: '/schema', hint: '把 schema 改成 $kInteractionSchemaVersion');
  }

  final id = decoded['id'] is String ? decoded['id'] as String : 'interaction';
  final title =
      decoded['title'] is String ? decoded['title'] as String : id;

  ExprProgram? compileWhen(Object? raw, String path) {
    if (raw == null) return null;
    if (raw is! String) {
      bad('when 必须是字符串表达式', field: path);
      return null;
    }
    final r = compileExpr(raw, allowedKeys: kInteractionContextKeys);
    if (!r.ok) bad('条件写错了：${r.error}', field: path);
    return r.program;
  }

  TextTemplate? compileText(Object? raw, String path, {bool required = false}) {
    if (raw == null) {
      if (required) bad('这个动作需要 text 文案', field: path);
      return null;
    }
    if (raw is! String) {
      bad('text 必须是字符串', field: path);
      return null;
    }
    final r = compileTemplate(raw, allowedKeys: kInteractionContextKeys);
    if (!r.ok) {
      bad('文案写错了：${r.error}', field: path);
      return null;
    }
    return r.template;
  }

  InteractionAction? parseAction(Object? raw, String path) {
    if (raw is! Map<String, dynamic>) {
      bad('动作必须是对象 { }', field: path);
      return null;
    }
    unknownKeys(raw, const {'action', 'when', 'text', 'label', 'params'}, path);

    final verbRaw = raw['action'];
    if (verbRaw is! String || verbRaw.isEmpty) {
      bad('缺少 action', field: '$path/action', hint: '可用：${kInteractionActions.join(' / ')}');
      return null;
    }
    if (!kInteractionActions.contains(verbRaw)) {
      bad('不支持的动作「$verbRaw」', field: '$path/action',
          hint: '可用：${kInteractionActions.join(' / ')}');
      return null;
    }

    final needsText = verbRaw == 'copyText' || verbRaw == 'toast';
    final text = compileText(raw['text'], '$path/text', required: needsText);
    final label = compileText(raw['label'], '$path/label');

    final params = <String, Object?>{};
    final p = raw['params'];
    if (p != null) {
      if (p is! Map<String, dynamic>) {
        bad('params 必须是对象', field: '$path/params');
      } else {
        if (verbRaw == 'jumpWeek') {
          unknownKeys(p, const {'week', 'delta'}, '$path/params');
          final w = p['week'];
          final d = p['delta'];
          if (w == null && d == null) {
            bad('jumpWeek 需要 week 或 delta', field: '$path/params');
          }
          if (w != null) {
            if (w is int && w >= 1) {
              params['week'] = w;
            } else {
              bad('week 必须是 ≥1 的整数', field: '$path/params/week');
            }
          }
          if (d != null) {
            if (d is int && d != 0) {
              params['delta'] = d;
            } else {
              bad('delta 必须是非 0 整数', field: '$path/params/delta');
            }
          }
        } else if (verbRaw == 'switchTab') {
          unknownKeys(p, const {'tab'}, '$path/params');
          final t = p['tab'];
          if (t is String && kInteractionTabs.contains(t)) {
            params['tab'] = t;
          } else {
            bad('tab 必须是 ${kInteractionTabs.join(' / ')}', field: '$path/params/tab');
          }
        } else {
          bad('「$verbRaw」不接受 params', field: '$path/params');
        }
      }
    } else if (verbRaw == 'switchTab' || verbRaw == 'jumpWeek') {
      bad('「$verbRaw」需要 params', field: '$path/params');
    }

    return InteractionAction(
      verb: verbRaw,
      when: compileWhen(raw['when'], '$path/when'),
      text: text,
      label: label,
      params: params,
    );
  }

  InteractionAction? cardTap;
  final moreMenu = <InteractionAction>[];

  final hooks = decoded['hooks'];
  if (hooks != null) {
    if (hooks is! Map<String, dynamic>) {
      bad('hooks 必须是对象', field: '/hooks');
    } else {
      unknownKeys(hooks, kInteractionHooks, '/hooks');
      final tap = hooks['card.tap'];
      if (tap != null) {
        cardTap = parseAction(tap, '/hooks/card.tap');
      }
      final menu = hooks['moreMenu'];
      if (menu != null) {
        if (menu is! List) {
          bad('moreMenu 必须是数组', field: '/hooks/moreMenu');
        } else {
          if (menu.length > 8) {
            bad('moreMenu 最多 8 项（现在 ${menu.length} 项）', field: '/hooks/moreMenu');
          }
          for (var i = 0; i < menu.length && i < 8; i++) {
            final a = parseAction(menu[i], '/hooks/moreMenu/$i');
            if (a != null) moreMenu.add(a);
          }
        }
      }
    }
  }

  if (issues.isNotEmpty) return InteractionParseResult(null, issues);

  return InteractionParseResult(
    InteractionSet(id: id, title: title, cardTap: cardTap, moreMenu: moreMenu),
    const [],
  );
}
