/// 从 AI 的自由回复里榨出"能用的东西"
///
/// AI 不会严格只输出 JSON：常见形态有 ```json 围栏、前后夹解释、多个候选、
/// 中文引号、CSV 混在正文里。这里只做一件事：**把它们逐一识别成 App 已有的插件/数据格式**，
/// 识别不出来就明确说"没找到可用内容"，绝不猜。
library;

import 'dart:convert';

import '../appearance/appearance.dart';
import '../plugins/interaction.dart';
import '../plugins/ui_bundle.dart';
import '../rules/rule_parse.dart';
import '../validate/issues.dart';

/// 识别结果的种类
enum AiPayloadKind { rules, appearance, interaction, ui, csv, none }

class AiPayload {
  final AiPayloadKind kind;

  /// 原文（JSON 或 CSV），交给对应解析器/导入流程
  final String text;

  /// 人话标题（界面上显示）
  final String title;

  /// 识别过程中的问题（kind == none 时给用户看）
  final List<Issue> issues;

  const AiPayload({
    required this.kind,
    required this.text,
    required this.title,
    this.issues = const [],
  });

  bool get isNone => kind == AiPayloadKind.none;
}

/// 从回复里找 ``` 围栏块（按语言标注优先）
List<String> _fencedBlocks(String reply) {
  final out = <String>[];
  final re = RegExp(r'```[a-zA-Z]*\s*\n([\s\S]*?)```');
  for (final m in re.allMatches(reply)) {
    final body = m.group(1)?.trim() ?? '';
    if (body.isNotEmpty) out.add(body);
  }
  return out;
}

/// 裸 JSON 对象：用括号配对扫描（忽略字符串里的括号）
List<String> _bareJsonObjects(String reply) {
  final out = <String>[];
  var i = 0;
  while (i < reply.length) {
    if (reply[i] != '{') {
      i++;
      continue;
    }
    var depth = 0;
    var inStr = false;
    var esc = false;
    var j = i;
    for (; j < reply.length; j++) {
      final c = reply[j];
      if (inStr) {
        if (esc) {
          esc = false;
        } else if (c == r'\') {
          esc = true;
        } else if (c == '"') {
          inStr = false;
        }
        continue;
      }
      if (c == '"') {
        inStr = true;
      } else if (c == '{') {
        depth++;
      } else if (c == '}') {
        depth--;
        if (depth == 0) {
          out.add(reply.substring(i, j + 1));
          break;
        }
      }
    }
    i = j > i ? j + 1 : i + 1;
  }
  return out;
}

/// CSV：至少两行、第一行含逗号、且能认出表头别名
bool _looksLikeCsv(String s) {
  final lines = s
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty && !l.startsWith('#'))
      .toList();
  if (lines.length < 2) return false;
  final head = lines.first;
  if (!head.contains(',') && !head.contains('\t')) return false;
  const hints = ['课程', '名称', '教师', '老师', '教室', '星期', '节', '周', 'name'];
  return hints.any(head.contains);
}

/// 识别 AI 回复
AiPayload parseAiReply(String reply) {
  final text = reply.trim();
  if (text.isEmpty) {
    return const AiPayload(
      kind: AiPayloadKind.none,
      text: '',
      title: '没有内容',
      issues: [Issue('回复是空的')],
    );
  }

  final jsonCandidates = <String>[
    ..._fencedBlocks(text),
    ..._bareJsonObjects(text),
  ];

  // 依次尝试四种插件格式：越具体的越先试
  for (final c in jsonCandidates) {
    Object? decoded;
    try {
      decoded = jsonDecode(c);
    } on FormatException {
      continue;
    }
    if (decoded is! Map<String, dynamic>) continue;

    // ui v1：有 tabs
    if (decoded.containsKey('tabs')) {
      final r = parseUi(c);
      if (r.ok) {
        return AiPayload(
          kind: AiPayloadKind.ui,
          text: c,
          title: '界面插件：${r.value!.title}',
        );
      }
    }
    // appearance v1：有 theme/background/card/grid/text 之一
    if (decoded.containsKey('theme') ||
        decoded.containsKey('background') ||
        decoded.containsKey('card') ||
        decoded.containsKey('grid')) {
      final r = parseAppearance(c);
      if (r.ok) {
        return AiPayload(
          kind: AiPayloadKind.appearance,
          text: c,
          title: '外观 mod：${r.value!.title}',
        );
      }
    }
    // interaction v1：有 hooks
    if (decoded.containsKey('hooks')) {
      final r = parseInteractions(c);
      if (r.ok) {
        return AiPayload(
          kind: AiPayloadKind.interaction,
          text: c,
          title: '交互插件：${r.value!.title}',
        );
      }
    }
    // rules v1：有 rules
    if (decoded.containsKey('rules')) {
      final r = RuleParser.parseSet(c);
      if (r.ok) {
        return AiPayload(
          kind: AiPayloadKind.rules,
          text: c,
          title: '导入规则：${r.value!.title}',
        );
      }
    }
  }

  // 再试 CSV（表格数据）
  for (final c in _fencedBlocks(text)) {
    if (_looksLikeCsv(c)) {
      return AiPayload(
        kind: AiPayloadKind.csv,
        text: c,
        title: '表格数据（${c.split('\n').where((l) => l.trim().isNotEmpty).length} 行）',
      );
    }
  }
  if (_looksLikeCsv(text)) {
    return AiPayload(
      kind: AiPayloadKind.csv,
      text: text,
      title: '表格数据（${text.split('\n').where((l) => l.trim().isNotEmpty).length} 行）',
    );
  }

  // 说清楚为什么
  final issues = <Issue>[];
  if (jsonCandidates.isNotEmpty) {
    issues.add(const Issue('找到了花括号内容，但不是任何已知插件格式',
        hint: '四类插件都需要 schema / id / 对应字段（rules、hooks、tabs…）'));
  } else {
    issues.add(const Issue('回复里没有 JSON 代码块，也没有像表格的内容',
        hint: '让 AI 只输出 JSON 或 CSV，不要加解释'));
  }
  return AiPayload(
    kind: AiPayloadKind.none,
    text: text,
    title: '没识别出可用内容',
    issues: issues,
  );
}

/// 给界面用的一句话结论
String describePayload(AiPayload p) => switch (p.kind) {
      AiPayloadKind.rules => '可安装为导入规则',
      AiPayloadKind.appearance => '可安装为外观 mod（只改界面）',
      AiPayloadKind.interaction => '可安装为交互插件',
      AiPayloadKind.ui => '可安装为界面插件',
      AiPayloadKind.csv => '可导入为课表数据（会先预览）',
      AiPayloadKind.none => '不可用',
    };
