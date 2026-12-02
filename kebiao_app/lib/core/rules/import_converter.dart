/// 对外唯一入口：`文本 + 规则集 → 标准行`。
///
/// 这是「通用表格导入」的稳定边界：UI 只认识 [ImportResult]，
/// 换一所学校只需要换一份 [RuleSet]，不动这里一行代码。
///
/// 多套规则（插件）时按顺序尝试：**第一个认领表头的规则集胜出**，
/// 都不认才报「表头无法识别」。插件排在内置规则之前，内置永远是兜底。
library;

import '../validate/issues.dart';
import 'builtin_rules.dart' show builtinRuleSet;
import 'rule_engine.dart';
import 'rule_error.dart';
import 'rule_spec.dart';

export 'rule_spec.dart' show ImportTarget, RuleSet;

/// 一次导入的结果
class ImportResult {
  /// 识别到的目标格式（unknown = 表头不认识）
  final ImportTarget target;

  /// 转换出的标准行（每行一条，`|` 分隔）
  final String standardText;

  /// 转换失败的行（带原始行号与原因），这些行**不会**进入 [standardText]
  final List<Issue> issues;

  final int converted;
  final int skipped;

  /// 命中的规则 id（未命中为空）
  final String ruleId;

  /// 命中的规则集 id（内置 = `kebiao.builtin`，插件 = 插件自己的 id）
  final String setId;

  const ImportResult({
    required this.target,
    required this.standardText,
    required this.issues,
    required this.converted,
    required this.skipped,
    this.ruleId = '',
    this.setId = '',
  });

  bool get ok => target != ImportTarget.unknown && converted > 0;

  /// 命中的是哪套规则（给用户一个"这次是谁干的"提示）
  String get sourceLabel {
    if (ruleId.isEmpty) return '';
    return setId.isEmpty || setId == ruleId ? ruleId : '$setId / $ruleId';
  }
}

class ImportConverter {
  /// 只用一个规则集（缺省=内置）
  static ImportResult convert(String input, {RuleSet? rules}) {
    final set = rules ?? builtinRuleSet();
    final hit = _trySet(input, set);
    if (hit != null) return hit;
    return _noMatch(input, set);
  }

  /// 多套规则按顺序尝试（插件在前、内置兜底）
  static ImportResult convertAll(String input, List<RuleSet> sets) {
    if (sets.isEmpty) return convert(input);
    for (final set in sets) {
      final hit = _trySet(input, set);
      if (hit != null) return hit;
    }
    return _noMatch(input, sets.last);
  }

  /// 用一套规则跑；返回 null = 这套规则不认这个表头（可以试下一套）
  static ImportResult? _trySet(String input, RuleSet set) {
    final table = RuleEngine.readTable(input, set.split);

    // 输入级错误（太大/超长行）：与规则无关，直接返回，不必再试别的规则集
    if (table.error != null) {
      return ImportResult(
        target: ImportTarget.unknown,
        standardText: '',
        issues: toIssues([table.error!]),
        converted: 0,
        skipped: 0,
        setId: set.id,
      );
    }

    // 空内容：不报错（用户刚打开页面时就是这种状态）
    if (table.isEmpty) {
      return ImportResult(
        target: ImportTarget.unknown,
        standardText: '',
        issues: const [],
        converted: 0,
        skipped: 0,
        setId: set.id,
      );
    }

    final rule = RuleEngine.pickRule(set, table);
    if (rule == null) return null;

    final run = RuleEngine.run(rule, table);
    return ImportResult(
      target: rule.target,
      standardText: run.lines.join('\n'),
      issues: toIssues(run.errors),
      converted: run.converted,
      skipped: run.skipped,
      ruleId: rule.id,
      setId: set.id,
    );
  }

  static ImportResult _noMatch(String input, RuleSet set) {
    final table = RuleEngine.readTable(input, set.split);
    return ImportResult(
      target: ImportTarget.unknown,
      standardText: '',
      issues: [Issue(set.noMatchMessage, line: table.headerLine)],
      converted: 0,
      skipped: 0,
      setId: set.id,
    );
  }
}
