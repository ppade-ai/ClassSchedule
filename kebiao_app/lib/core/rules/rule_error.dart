/// 插件规则体系的**唯一错误契约**（7 字段）。
///
/// 任何一个错误——无论是规则文件写错、输入超限，还是某一行数据不合法——都用
/// [RuleError] 表达，绝不抛异常给 UI。7 个字段的分工：
///
/// | 字段 | 含义 | 谁用它 |
/// |------|------|--------|
/// | `code` | 机器码（`field.invalid` 等），不随文案变化 | 测试、插件页诊断 |
/// | `ruleId` | 出错的规则 id（空 = 与具体规则无关，如输入超限） | 多规则插件定位 |
/// | `path` | 规则内的 JSON 指针（`/rules/0/fields/3`） | 插件作者改规则 |
/// | `line` | 输入文本的原始行号（0 = 非行级） | 用户定位那一行 |
/// | `field` | 目标格式字段名（空 = 非字段级） | 高亮出错的列 |
/// | `message` | 给人看的中文说明 | 用户 |
/// | `hint` | 怎么修的建议（可空） | 用户 / AI 生成插件时自纠 |
library;

import '../validate/issues.dart';

/// 错误码：稳定、可断言、可被 UI 分类展示。
abstract final class RuleErrorCode {
  /// 输入字节数超过上限
  static const String inputTooLarge = 'input.tooLarge';

  /// 输入行数超过上限
  static const String inputTooManyRows = 'input.tooManyRows';

  /// 某一行超长（单行上限与内核文件级防护一致）
  static const String inputTooLongLine = 'input.tooLongLine';

  /// 规则声明的必需列在表头里找不到（规则检测失败）
  static const String headerMissing = 'header.missing';

  /// 所有规则都不认这个表头
  static const String headerUnknown = 'header.unknown';

  /// 必填字段为空
  static const String fieldRequired = 'field.required';

  /// 字段值不合法（枚举/范围/格式）
  static const String fieldInvalid = 'field.invalid';

  /// 跨字段关系检查失败（如 结束节 < 起始节）
  static const String checkFailed = 'check.failed';

  /// 规则文件本身不合法
  static const String ruleParse = 'rule.parse';

  /// 规则里出现未知键（防止拼写错误被静默忽略）
  static const String ruleUnknownKey = 'rule.parse.unknownKey';

  /// 规则里出现未知算子
  static const String ruleUnknownOp = 'rule.parse.unknownOp';

  /// 规则规模超过硬上限
  static const String ruleLimit = 'rule.limit';

  /// 规则不支持该 schema 版本
  static const String ruleSchema = 'rule.schema';
}

class RuleError {
  final String code;
  final String ruleId;
  final String path;
  final int line;
  final String field;
  final String message;
  final String hint;

  const RuleError({
    required this.code,
    required this.message,
    this.ruleId = '',
    this.path = '',
    this.line = 0,
    this.field = '',
    this.hint = '',
  });

  /// 转成 UI 认的问题模型（行号 + 原因 + 字段 + 建议都带上）
  ///
  /// 以前只转 message/line：插件页想说"第 3 行的「星期」列不合格"时，
  /// field 与 hint 已经在转换时丢了，只能重新解析文案。
  Issue toIssue() => Issue(
        message,
        line: line,
        field: field,
        hint: hint,
      );

  @override
  String toString() {
    final where = line > 0 ? '第$line行 ' : '';
    final at = field.isEmpty ? '' : '[$field] ';
    return '$code: $where$at$message${hint.isEmpty ? '' : '（$hint）'}';
  }
}

/// 把规则/行错误批量转成 UI 问题列表
List<Issue> toIssues(List<RuleError> errors) =>
    errors.map((e) => e.toIssue()).toList();
