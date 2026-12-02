/// 插件规则 **schema v1**：把「外部表格文本」变成内核标准行的**纯数据**描述。
///
/// 为什么是数据而不是代码（四条铁律，决定了它是安全的）：
/// 1. **规则是 JSON，解释器是内核代码**：规则无法注入逻辑、无法生成 Dart 代码；
/// 2. **解释器没有 I/O 原语**：算子表是封闭的（只有 const/default/map/regex），
///    规则不能读文件、不能联网、不能写文件；
/// 3. **硬上限由内核强制**：规则既不能声明也不能放宽（见下方常量）；
/// 4. **字段合法性由内核按目标格式强制**：规则只说「从哪一列来、怎么变形」，
///    类型/范围/枚举/跨字段关系一律由内核校验，所以写坏的规则也产不出非法标准行。
///
/// 四个原语的对应关系：
/// - `split`   → [SplitSpec]（怎么切成行/单元格）
/// - `select`  → [FieldSpec.from]（哪个字段取哪一列，支持别名与优先级）
/// - `transform` → [ValueOp] 列表（值变形流水线）
/// - `emit`    → [ImportTarget]（交给内核哪个序列化器）
library;

/// 规则文件支持的 schema 版本（不匹配直接拒绝，不做猜测式兼容）
const int kRuleSchemaVersion = 1;

/// —— 硬上限（规则不可申明、不可放宽）——
/// 一个插件文件最多几条规则
const int kMaxRulesPerPlugin = 32;

/// 一条规则最多几个字段
const int kMaxFieldsPerRule = 32;

/// 一个字段最多几个变形算子（防止「用规则写程序」）
const int kMaxOpsPerField = 8;

/// 一个字段最多几个列名别名
const int kMaxAliasesPerField = 8;

/// map 算子最多几个映射项
const int kMaxMapEntries = 256;

/// 正则最长多少字符（防止灾难性回溯；只是第一道闸门）
const int kMaxRegexLength = 200;

/// 正则算子最多吃多长的值（真正的防回溯闸门：长文本一律不进正则引擎）
const int kMaxRegexInputLength = 256;

/// 输入上限与内核文件级防护保持一致（见 validate/validator.dart）
/// 字节数与行数由 [RuleEngine] 直接引用 validator 常量，不在此重复定义。

/// 目标格式：即 `emit` 交给内核哪个序列化器
enum ImportTarget {
  /// 基础课表（13 字段）
  base,

  /// 调课/临时课（15 字段）
  patch,

  /// 未识别
  unknown,
}

/// 值变形算子（封闭集合，新增算子必须改内核代码 = 一次人工评审）
sealed class ValueOp {
  const ValueOp();
}

/// 常量：忽略单元格内容，恒取该值（字段没有来源列时用）
final class ConstOp extends ValueOp {
  const ConstOp(this.value);
  final String value;
}

/// 默认值：单元格为空时用它（非空不覆盖）
final class DefaultOp extends ValueOp {
  const DefaultOp(this.value);
  final String value;
}

/// 枚举归一：把各种写法映射成内核认识的值
///
/// [onUnknown] 默认 `keep`（原样放行，交给内核用标准文案报错），
/// 设成 `error` 则立刻报错（规则作者想严格约束写法时用）。
final class MapOp extends ValueOp {
  MapOp(this.values, {this.ignoreCase = false, this.onUnknown = MapOnUnknown.keep});
  final Map<String, String> values;
  final bool ignoreCase;
  final MapOnUnknown onUnknown;

  late final Map<String, String> _lowered = ignoreCase
      ? {for (final e in values.entries) e.key.toLowerCase(): e.value}
      : const {};

  /// 查表；未命中返回 null（由调用方决定放行或报错）
  String? lookup(String v) =>
      values[v] ?? (ignoreCase ? _lowered[v.toLowerCase()] : null);
}

/// map 未命中时的行为
enum MapOnUnknown {
  /// 原样放行（下游内核校验会给出标准文案）
  keep,

  /// 立刻报错（文案列出所有允许值）
  error,
}

/// 正则：两种模式
/// - 校验模式（默认）：必须命中，值不变（例：颜色 `^#[0-9a-fA-F]{6}$`）
/// - 提取模式（`extract: true`）：取第 [group] 组作为新值（例：`第(\d+)节` → `1`）
final class RegexOp extends ValueOp {
  const RegexOp(this.pattern,
      {this.regex, this.extract = false, this.group = 1, this.example = ''});
  final String pattern;
  final RegExp? regex; // 解析期编译好，运行期不再编译
  final bool extract;
  final int group;
  final String example; // 报错时给个格式示例
}

/// 字段声明：目标格式里的一个字段
class FieldSpec {
  const FieldSpec({
    required this.name,
    required this.label,
    this.from = const [],
    this.required = false,
    this.ops = const [],
  });

  /// 目标格式的字段名（必须是内核认识的，见 rule_emit.dart）
  final String name;

  /// 中文名（错误信息用；空则回退到 [name]）
  final String label;

  /// 列名别名，**按优先级排列**：先找到哪列就用哪列
  final List<String> from;

  /// 是否必填（在校验流水线之后判断，所以「默认值 + 必填」是合法的）
  final bool required;

  final List<ValueOp> ops;

  String get display => label.isEmpty ? name : label;

  /// 是否自带种子值（有 const/default 时，空单元格也要跑一遍算子）
  bool get seedsValue => ops.any((o) => o is ConstOp || o is DefaultOp);
}

/// 跨字段关系检查
enum CheckKind {
  /// 数值关系：left ≥ right
  gte,

  /// 至少一个字段非空
  requireAny,
}

class CheckSpec {
  const CheckSpec({
    required this.kind,
    required this.message,
    this.left = '',
    this.right = '',
    this.anyOf = const [],
  });
  final CheckKind kind;

  /// 文案模板，占位符：`{left}` `{right}` `{value}` `{label}`
  final String message;
  final String left;
  final String right;
  final List<String> anyOf;
}

/// 表头检测：任一「组」的全部字段都取到了列，即认为这条规则适用
class DetectSpec {
  const DetectSpec(this.anyOf);

  /// 组内是字段名（不是列名），AND；组之间是 OR
  final List<List<String>> anyOf;

  bool matches(Set<String> resolvedFields) =>
      anyOf.any((group) => group.every(resolvedFields.contains));
}

/// 一条导入规则
class ImportRule {
  const ImportRule({
    required this.id,
    required this.title,
    required this.target,
    required this.detect,
    required this.fields,
    this.checks = const [],
  });

  final String id;
  final String title;
  final ImportTarget target;
  final DetectSpec detect;
  final List<FieldSpec> fields;
  final List<CheckSpec> checks;
}

/// 输入怎么切（一份输入只有一个切法，所以放在规则集上而不是规则上）
class SplitSpec {
  const SplitSpec({
    this.header = true,
    this.comment = '#',
    this.delimiter = 'auto',
  });

  /// 第一行是否为表头
  final bool header;

  /// 整行注释前缀（空串 = 不识别注释）
  final String comment;

  /// `auto`（按首行是否含 \t 判定）/ `,` / `\t` / `;`
  final String delimiter;
}

/// 一个插件文件（= 一份规则集）
class RuleSet {
  const RuleSet({
    required this.schema,
    required this.id,
    required this.title,
    required this.rules,
    this.split = const SplitSpec(),
    this.noMatchMessage = '表头无法识别：请使用模板中的列名',
  });

  final int schema;
  final String id;
  final String title;
  final SplitSpec split;
  final String noMatchMessage;
  final List<ImportRule> rules;

}
