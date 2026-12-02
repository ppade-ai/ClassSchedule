/// 规则解释器：`split` → `select` → `transform` → `emit` 四步流水线。
///
/// 安全边界（与 rule_spec.dart 的铁律一一对应）：
/// - 只读一个 `String`，**没有任何 I/O 原语**（不碰文件、不联网、不看时钟）
/// - 算子表封闭（const/default/map/regex），没有循环、递归、跳转
/// - 输入字节数/行数上限直接复用内核 `validator.dart` 的常量
/// - 单行失败只影响该行，绝不抛异常给上层
library;

import 'dart:convert';

import '../validate/validator.dart'
    show kMaxFileBytes, kMaxLineLength, kMaxLines;
import 'rule_emit.dart' show emitStandardLine;
import 'rule_error.dart';
import 'rule_spec.dart';

/// 切好的表格：有效行（含表头）+ 表头列索引
class RuleTable {
  RuleTable({
    required this.rows,
    required this.delimiter,
    required this.headerColumns,
    this.hasHeader = true,
    this.error,
  });

  /// 有效行：(原始行号, 原文)，注释与空行已剔除
  final List<(int, String)> rows;
  final String delimiter;

  /// 表头名 → 列号（同名列取最后一列，与历史行为一致）
  final Map<String, int> headerColumns;

  /// 第一行是否为表头（是则数据从第 2 行开始）
  final bool hasHeader;
  final RuleError? error;

  bool get isEmpty => rows.isEmpty;

  int get headerLine => rows.isEmpty ? 0 : rows.first.$1;
}

class RuleRunResult {
  final List<String> lines;
  final List<RuleError> errors;
  final int converted;
  final int skipped;

  const RuleRunResult({
    required this.lines,
    required this.errors,
    required this.converted,
    required this.skipped,
  });

  static const empty = RuleRunResult(lines: [], errors: [], converted: 0, skipped: 0);
}

/// 零宽字符/多余 BOM：从网页、微信、Word 复制表头时常夹带，
/// 肉眼与模板一模一样，但列名比较会失败（"表头无法识别"却看不出差别）。
final RegExp _invisibleChars = RegExp(r'[\u200B-\u200D\u2060\uFEFF]');

class RuleEngine {
  /// split 阶段：文本 → 表格
  static RuleTable readTable(String input, SplitSpec split) {
    final bytes = utf8.encode(input).length;
    if (bytes > kMaxFileBytes) {
      return RuleTable(
        rows: const [],
        delimiter: ',',
        headerColumns: const {},
        error: RuleError(
          code: RuleErrorCode.inputTooLarge,
          message: '输入超过大小上限（${kMaxFileBytes ~/ (1024 * 1024)}MB）',
        ),
      );
    }

    final rawLines = input
        .replaceAll(_invisibleChars, '') // BOM / 零宽空格：一律清掉再切
        .split('\n')
        .map((l) => l.endsWith('\r') ? l.substring(0, l.length - 1) : l)
        .toList();
    if (rawLines.length > kMaxLines) {
      return RuleTable(
        rows: const [],
        delimiter: ',',
        headerColumns: const {},
        error: RuleError(
          code: RuleErrorCode.inputTooManyRows,
          message: '输入行数(${rawLines.length})超过上限（$kMaxLines 行）',
        ),
      );
    }

    final kept = <(int, String)>[];
    for (var i = 0; i < rawLines.length; i++) {
      final t = rawLines[i].trim();
      if (t.isEmpty) continue;
      if (split.comment.isNotEmpty && t.startsWith(split.comment)) continue;
      // 单行上限：与内核文件级防护一致（超长行会让解析与正则做无谓的巨大工作量）
      if (rawLines[i].length > kMaxLineLength) {
        return RuleTable(
          rows: const [],
          delimiter: ',',
          headerColumns: const {},
          error: RuleError(
            code: RuleErrorCode.inputTooLongLine,
            line: i + 1,
            message: '第${i + 1}行超长（${rawLines[i].length} > $kMaxLineLength 字符），'
                '请检查是否有一整段文字挤在一格里',
          ),
        );
      }
      kept.add((i + 1, rawLines[i]));
    }
    if (kept.isEmpty) {
      return RuleTable(rows: kept, delimiter: ',', headerColumns: const {});
    }

    final delimiter = pickDelimiter(split.delimiter, kept.first.$2);
    final columns = <String, int>{};
    if (split.header) {
      final cells = splitCells(kept.first.$2, delimiter);
      for (var i = 0; i < cells.length; i++) {
        final name = cells[i].trim();
        if (name.isNotEmpty) columns[name] = i;
      }
    }
    return RuleTable(
      rows: kept,
      delimiter: delimiter,
      headerColumns: columns,
      hasHeader: split.header,
    );
  }

  /// select 阶段：这条规则实际取到了哪些字段（字段名集合）
  static Set<String> resolvedFields(ImportRule rule, RuleTable table) {
    final out = <String>{};
    for (final f in rule.fields) {
      if (resolveColumn(f, table.headerColumns) != null) out.add(f.name);
    }
    return out;
  }

  /// 字段 → 列号（按别名顺序取第一个命中的列）
  static int? resolveColumn(FieldSpec f, Map<String, int> headerColumns) {
    for (final alias in f.from) {
      final i = headerColumns[alias];
      if (i != null) return i;
    }
    return null;
  }

  /// 按规则集顺序挑第一条适用的规则（顺序即优先级）
  static ImportRule? pickRule(RuleSet set, RuleTable table) {
    for (final r in set.rules) {
      if (r.detect.matches(resolvedFields(r, table))) return r;
    }
    return null;
  }

  /// transform + emit 阶段：逐行转换
  static RuleRunResult run(ImportRule rule, RuleTable table) {
    if (table.error != null) {
      return RuleRunResult(
        lines: const [],
        errors: [table.error!],
        converted: 0,
        skipped: 0,
      );
    }

    // 列解析一次即可（表头固定）
    final columnOf = <String, int?>{};
    for (final f in rule.fields) {
      columnOf[f.name] = resolveColumn(f, table.headerColumns);
    }

    final lines = <String>[];
    final errors = <RuleError>[];
    var converted = 0;
    var skipped = 0;

    final bodyStart = table.hasHeader ? 1 : 0;
    final body = table.rows.skip(bodyStart);
    if (body.isEmpty) {
      return RuleRunResult(
        lines: lines,
        errors: errors,
        converted: converted,
        skipped: skipped,
      );
    }

    for (final (lineNo, raw) in body) {
      final cells = splitCells(raw, table.delimiter);
      final values = <String, String>{};
      RuleError? rowError;

      for (final f in rule.fields) {
        final col = columnOf[f.name];
        var v = (col != null && col < cells.length) ? cells[col].trim() : '';
        if (v.isEmpty && !f.required && !f.seedsValue) {
          values[f.name] = '';
          continue;
        }
        for (final op in f.ops) {
          final applied = _applyOp(op, v, f, rule.id, lineNo);
          rowError = applied.error;
          v = applied.value;
          if (rowError != null) break;
        }
        if (rowError != null) break;
        if (f.required && v.isEmpty) {
          rowError = RuleError(
            code: RuleErrorCode.fieldRequired,
            ruleId: rule.id,
            line: lineNo,
            field: f.name,
            message: '${f.display}不能为空',
          );
          break;
        }
        values[f.name] = v;
      }

      if (rowError == null) {
        for (final check in rule.checks) {
          rowError = _runCheck(check, values, rule.id, lineNo);
          if (rowError != null) break;
        }
      }

      if (rowError == null) {
        final emitted = emitStandardLine(
          rule.target,
          values,
          ruleId: rule.id,
          line: lineNo,
        );
        rowError = emitted.error;
        if (rowError == null) {
          lines.add(emitted.line!);
          converted++;
          continue;
        }
      }

      errors.add(rowError);
      skipped++;
    }

    return RuleRunResult(
      lines: lines,
      errors: errors,
      converted: converted,
      skipped: skipped,
    );
  }

  // ---------------- 算子 ----------------

  static ({String value, RuleError? error}) _applyOp(
    ValueOp op,
    String v,
    FieldSpec f,
    String ruleId,
    int lineNo,
  ) {
    RuleError bad(String message, {String hint = ''}) => RuleError(
          code: RuleErrorCode.fieldInvalid,
          ruleId: ruleId,
          line: lineNo,
          field: f.name,
          message: message,
          hint: hint.isEmpty ? (f.display.isEmpty ? '' : '字段：${f.display}') : hint,
        );

    switch (op) {
      case ConstOp(:final value):
        return (value: value, error: null);

      case DefaultOp(:final value):
        return (value: v.isEmpty ? value : v, error: null);

      case MapOp():
        final hit = op.lookup(v);
        if (hit != null) return (value: hit, error: null);
        if (v.isEmpty) return (value: v, error: null);
        if (op.onUnknown == MapOnUnknown.keep) return (value: v, error: null);
        return (
          value: v,
          error: bad('${f.display}「$v」无效（应为 ${op.values.keys.join('/')}）'),
        );

      case RegexOp(:final regex, :final extract, :final group, :final example):
        final re = regex;
        if (re == null) return (value: v, error: null); // 解析期已拦，理论上不会到
        // ★ 正则只吃短值：规则是 AI 生成的数据，一条 `^(\d+)+$` 配上 40 位数字
        //   就能让 irregexp 指数回溯、整页 UI 卡死。超长值直接判错，不进正则引擎。
        if (v.length > kMaxRegexInputLength) {
          return (
            value: v,
            error: bad('${f.display}「${v.substring(0, 20)}…」过长（超过 $kMaxRegexInputLength 字符）'),
          );
        }
        if (!extract) {
          if (re.hasMatch(v)) return (value: v, error: null);
          return (
            value: v,
            error: bad(
              example.isEmpty
                  ? '${f.display}「$v」格式不正确'
                  : '${f.display}「$v」无效（应为 $example）',
            ),
          );
        }
        final m = re.firstMatch(v);
        if (m == null) {
          return (value: v, error: bad('${f.display}「$v」中找不到需要的内容'));
        }
        // group 越界必须自己判：Match.group 越界会抛 RangeError，违背「不抛异常给 UI」
        final safeGroup = (group < 0 || group > m.groupCount) ? null : group;
        final picked = safeGroup == null ? null : m.group(safeGroup);
        if (picked == null) {
          return (value: v, error: bad('${f.display}「$v」缺少第 $group 组内容'));
        }
        return (value: picked.trim(), error: null);
    }
  }

  static RuleError? _runCheck(
    CheckSpec check,
    Map<String, String> values,
    String ruleId,
    int lineNo,
  ) {
    switch (check.kind) {
      case CheckKind.gte:
        final leftRaw = values[check.left] ?? '';
        final rightRaw = values[check.right] ?? '';
        final left = int.tryParse(leftRaw);
        final right = int.tryParse(rightRaw);
        if (left == null || right == null) {
          return RuleError(
            code: RuleErrorCode.checkFailed,
            ruleId: ruleId,
            line: lineNo,
            field: check.left,
            message: _fill(check.message, {
              'left': leftRaw,
              'right': rightRaw,
            }),
          );
        }
        if (left >= right) return null;
        return RuleError(
          code: RuleErrorCode.checkFailed,
          ruleId: ruleId,
          line: lineNo,
          field: check.left,
          message: _fill(check.message, {
            'left': leftRaw,
            'right': rightRaw,
            'value': leftRaw,
          }),
        );

      case CheckKind.requireAny:
        for (final name in check.anyOf) {
          if ((values[name] ?? '').trim().isNotEmpty) return null;
        }
        return RuleError(
          code: RuleErrorCode.checkFailed,
          ruleId: ruleId,
          line: lineNo,
          field: check.anyOf.isEmpty ? '' : check.anyOf.first,
          message: check.message,
        );
    }
  }

  static String _fill(String template, Map<String, String> vars) {
    var out = template;
    for (final e in vars.entries) {
      out = out.replaceAll('{${e.key}}', e.value);
    }
    return out;
  }

  // ---------------- 切分 ----------------

  /// `auto` = 首行含制表符就当 TSV（用户从 Excel/WPS 直接粘贴的形态）
  static String pickDelimiter(String declared, String firstLine) {
    if (declared != 'auto') return declared;
    return firstLine.contains('\t') ? '\t' : ',';
  }

  /// 拆一行：支持双引号包裹、内部 `""` 表示一个双引号
  ///
  /// 两个坑（都会让列错位、报到毫不相关的地方）：
  /// - 只有**单元格开头**的 `"` 才当引号：`王"小"明` 里的引号是普通字符
  /// - 引号没闭合时整行按普通文本重切一遍，而不是把后面的分隔符全吞掉
  static List<String> splitCells(String line, String delimiter) {
    if (delimiter.isEmpty) return [line];
    final out = <String>[];
    final buf = StringBuffer();
    var inQuotes = false;
    var atCellStart = true;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < line.length && line[i + 1] == '"') {
            buf.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          buf.write(ch);
        }
      } else if (ch == '"' && atCellStart) {
        inQuotes = true;
        atCellStart = false;
      } else if (ch == delimiter) {
        out.add(buf.toString());
        buf.clear();
        atCellStart = true;
      } else {
        buf.write(ch);
        atCellStart = false;
      }
    }
    if (inQuotes) {
      // 未闭合：退回朴素切分（宁可多一列错误，也不要静默吞掉整行）
      return line.split(delimiter).map((e) => e.trim()).toList();
    }
    out.add(buf.toString());
    return out;
  }
}
