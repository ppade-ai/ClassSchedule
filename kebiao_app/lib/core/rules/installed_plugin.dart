/// 一个"已安装"的插件：磁盘上的原始文件 + 解析结果
///
/// 解析失败的文件也保留在列表里（带错误），否则用户装错一个插件后
/// 界面上什么都不显示，只能去文件管理器里翻。
library;

import 'rule_error.dart';
import 'rule_spec.dart';

class InstalledPlugin {
  /// 磁盘文件名（`plugins/<名>.json`），删除时用
  final String fileName;

  /// 解析出的规则集；null = 文件不合法
  final RuleSet? rules;

  /// 解析失败的原因（7 字段契约）
  final List<RuleError> errors;

  const InstalledPlugin({
    required this.fileName,
    this.rules,
    this.errors = const [],
  });

  bool get usable => rules != null;

  /// 显示名：优先规则集里的 title
  String get title {
    final t = (rules?.title ?? '').trim();
    return t.isEmpty ? fileName : t;
  }

  /// 副标题：`id · N 条规则`（解析失败时为空）
  String get detail {
    final r = rules;
    if (r == null) return '规则不合法（${errors.length} 处问题）';
    return '${r.id} · ${r.rules.length} 条规则';
  }
}
