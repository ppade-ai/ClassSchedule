/// 校验问题模型（供 UI 标红 / 悬浮提示 / 预览列表）
library;

enum IssueSeverity { error, warning }

class Issue {
  final int line; // 行号（从 1 开始；0 = 非行级问题）
  final String message;
  final IssueSeverity severity;

  /// 出问题的字段名（规则导入会带；空 = 非字段级）
  ///
  /// 保留它是为了插件页能给"哪一列错了"的精确指引 —— 以前这些信息在
  /// rule_error → Issue 的转换里被丢掉，UI 只剩一句 message。
  final String field;

  /// 修复建议（可空）
  final String hint;

  const Issue(
    this.message, {
    this.line = 0,
    this.severity = IssueSeverity.error,
    this.field = '',
    this.hint = '',
  });

  @override
  String toString() =>
      line > 0 ? '第$line行: $message' : message;
}

/// 解析结果：值 + 问题列表
class ParseResult<T> {
  final T? value;
  final List<Issue> issues;

  const ParseResult(this.value, this.issues);

  bool get ok => issues.isEmpty;
}
