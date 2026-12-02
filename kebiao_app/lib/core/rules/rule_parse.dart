/// 规则文件（JSON）→ [RuleSet] 的**严格**解析器。
///
/// 设计原则：宁可在加载期报错，也不在运行期静默降级。
/// - 未知键 → 报错（防止 `"required": true` 拼成 `"require": true` 后被无声忽略）
/// - 未知算子 / schema 版本不符 / 规模超限 → 报错
/// - 字段名必须是内核认识的目标字段；目标格式的必填字段必须齐全
/// - 每条错误都带 JSON 指针（`path`），插件作者/AI 能直接定位
library;

import 'dart:convert';

import 'rule_emit.dart'
    show kTargetFields, kTargetLabels, kTargetRequiredFields;
import 'rule_error.dart';
import 'rule_spec.dart';

class RuleParseResult {
  final RuleSet? value;
  final List<RuleError> errors;

  const RuleParseResult(this.value, this.errors);

  bool get ok => value != null && errors.isEmpty;
}

class RuleParser {
  /// 解析一个插件规则文件
  static RuleParseResult parseSet(String jsonText) {
    final errors = <RuleError>[];
    if (jsonText.trim().isEmpty) {
      errors.add(const RuleError(
        code: RuleErrorCode.ruleParse,
        message: '规则文件为空',
      ));
      return RuleParseResult(null, errors);
    }
    Object? decoded;
    try {
      decoded = jsonDecode(jsonText);
    } on FormatException catch (e) {
      errors.add(RuleError(
        code: RuleErrorCode.ruleParse,
        message: '规则文件不是合法 JSON：${e.message}',
        hint: '检查引号、逗号与括号是否配对',
      ));
      return RuleParseResult(null, errors);
    }
    if (decoded is! Map<String, dynamic>) {
      errors.add(const RuleError(
        code: RuleErrorCode.ruleParse,
        message: '规则文件顶层必须是对象 { }',
      ));
      return RuleParseResult(null, errors);
    }
    final set = parseSetMap(decoded, errors: errors);
    return RuleParseResult(errors.isEmpty ? set : null, errors);
  }

  /// 从已解码的 Map 解析（供测试与内置规则使用）
  static RuleSet? parseSetMap(Map<String, dynamic> m, {List<RuleError>? errors}) {
    final c = _Ctx(errors ?? <RuleError>[]);
    _checkKeys(c, m, '', const {'schema', 'id', 'title', 'noMatch', 'split', 'rules'});

    final schema = _int(c, m, 'schema', '', dflt: 0);
    if (schema != kRuleSchemaVersion) {
      c.bad(
        RuleErrorCode.ruleSchema,
        '/schema',
        '不支持的规则版本 $schema（当前支持 v$kRuleSchemaVersion）',
        hint: '把 schema 改成 $kRuleSchemaVersion',
      );
    }

    final id = _str(c, m, 'id', '', dflt: 'plugin');
    final title = _str(c, m, 'title', '');
    final noMatch = _str(c, m, 'noMatch', '', dflt: '表头无法识别：请使用模板中的列名');
    final split = _split(c, m['split'], '/split');

    final rawRules = m['rules'];
    final rules = <ImportRule>[];
    if (rawRules is! List) {
      c.bad(RuleErrorCode.ruleParse, '/rules', 'rules 必须是数组');
    } else if (rawRules.isEmpty) {
      c.bad(RuleErrorCode.ruleParse, '/rules', 'rules 不能为空');
    } else if (rawRules.length > kMaxRulesPerPlugin) {
      c.bad(
        RuleErrorCode.ruleLimit,
        '/rules',
        '规则数 ${rawRules.length} 超过上限 $kMaxRulesPerPlugin',
      );
    } else {
      for (var i = 0; i < rawRules.length; i++) {
        final path = '/rules/$i';
        final raw = rawRules[i];
        if (raw is! Map<String, dynamic>) {
          c.bad(RuleErrorCode.ruleParse, path, '规则必须是对象');
          continue;
        }
        final r = _rule(c, raw, path);
        if (r != null) rules.add(r);
      }
    }

    if (!c.ok) return null;
    return RuleSet(
      schema: schema,
      id: id,
      title: title,
      split: split,
      noMatchMessage: noMatch,
      rules: rules,
    );
  }

  // ---------------- 规则 ----------------

  static ImportRule? _rule(_Ctx c, Map<String, dynamic> m, String path) {
    _checkKeys(c, m, path, const {'id', 'title', 'target', 'detect', 'fields', 'checks'});

    final id = _str(c, m, 'id', path, dflt: 'rule');
    final title = _str(c, m, 'title', path);
    c.ruleId = id;

    final targetName = _str(c, m, 'target', path, dflt: '');
    final target = switch (targetName.trim().toLowerCase()) {
      'base' => ImportTarget.base,
      'patch' => ImportTarget.patch,
      _ => null,
    };
    if (target == null) {
      c.bad(
        RuleErrorCode.ruleParse,
        '$path/target',
        'target「$targetName」无效（只能是 base 或 patch）',
      );
      return null;
    }

    // 检测
    final detectRaw = m['detect'];
    var detect = const DetectSpec([]);
    if (detectRaw is! Map<String, dynamic>) {
      c.bad(RuleErrorCode.ruleParse, '$path/detect', 'detect 必须是对象');
    } else {
      _checkKeys(c, detectRaw, '$path/detect', const {'anyOf'});
      final groups = detectRaw['anyOf'];
      if (groups is! List || groups.isEmpty) {
        c.bad(RuleErrorCode.ruleParse, '$path/detect/anyOf', 'anyOf 必须是非空数组');
      } else {
        final parsed = <List<String>>[];
        for (var i = 0; i < groups.length; i++) {
          final g = groups[i];
          if (g is! List || g.isEmpty || g.any((x) => x is! String)) {
            c.bad(
              RuleErrorCode.ruleParse,
              '$path/detect/anyOf/$i',
              '每组必须是「字段名」组成的非空字符串数组',
            );
            continue;
          }
          parsed.add(g.cast<String>().map((s) => s.trim()).toList());
        }
        detect = DetectSpec(parsed);
      }
    }

    // 字段
    final fieldsRaw = m['fields'];
    final fields = <FieldSpec>[];
    if (fieldsRaw is! List) {
      c.bad(RuleErrorCode.ruleParse, '$path/fields', 'fields 必须是数组');
    } else if (fieldsRaw.isEmpty) {
      c.bad(RuleErrorCode.ruleParse, '$path/fields', 'fields 不能为空');
    } else if (fieldsRaw.length > kMaxFieldsPerRule) {
      c.bad(
        RuleErrorCode.ruleLimit,
        '$path/fields',
        '字段数 ${fieldsRaw.length} 超过上限 $kMaxFieldsPerRule',
      );
    } else {
      final seen = <String>{};
      for (var i = 0; i < fieldsRaw.length; i++) {
        final fpath = '$path/fields/$i';
        final raw = fieldsRaw[i];
        if (raw is! Map<String, dynamic>) {
          c.bad(RuleErrorCode.ruleParse, fpath, '字段必须是对象');
          continue;
        }
        final f = _field(c, raw, fpath, target);
        if (f == null) continue;
        if (!seen.add(f.name)) {
          c.bad(
            RuleErrorCode.ruleParse,
            '$fpath/name',
            '字段「${f.name}」重复声明',
            hint: '同一字段只能出现一次，别名请写进 from 数组',
          );
          continue;
        }
        fields.add(f);
      }
    }

    // 检测组引用的字段必须真实存在
    for (var i = 0; i < detect.anyOf.length; i++) {
      for (final name in detect.anyOf[i]) {
        if (!fields.any((f) => f.name == name)) {
          c.bad(
            RuleErrorCode.ruleParse,
            '$path/detect/anyOf/$i',
            'detect 引用了未声明的字段「$name」',
            hint: 'detect 里写的是字段名，不是列名',
          );
        }
      }
    }

    // 目标格式的必填字段必须齐全（否则规则永远产不出合法行）
    final required = kTargetRequiredFields[target] ?? const <String>{};
    for (final name in required) {
      if (!fields.any((f) => f.name == name)) {
        c.bad(
          RuleErrorCode.ruleParse,
          '$path/fields',
          '缺少 $targetName 格式的必需字段「$name」',
          hint: '必需字段：${required.join(', ')}',
          field: name,
        );
      }
    }

    // 关系检查
    final checks = <CheckSpec>[];
    final checksRaw = m['checks'];
    if (checksRaw != null) {
      if (checksRaw is! List) {
        c.bad(RuleErrorCode.ruleParse, '$path/checks', 'checks 必须是数组');
      } else {
        for (var i = 0; i < checksRaw.length; i++) {
          final cpath = '$path/checks/$i';
          final raw = checksRaw[i];
          if (raw is! Map<String, dynamic>) {
            c.bad(RuleErrorCode.ruleParse, cpath, '检查必须是对象');
            continue;
          }
          final spec = _check(c, raw, cpath, fields);
          if (spec != null) checks.add(spec);
        }
      }
    }

    return ImportRule(
      id: id,
      title: title,
      target: target,
      detect: detect,
      fields: fields,
      checks: checks,
    );
  }

  static FieldSpec? _field(
    _Ctx c,
    Map<String, dynamic> m,
    String path,
    ImportTarget target,
  ) {
    _checkKeys(c, m, path, const {'name', 'label', 'from', 'required', 'ops'});

    final name = _str(c, m, 'name', path, dflt: '').trim();
    if (name.isEmpty) {
      c.bad(RuleErrorCode.ruleParse, '$path/name', '字段名不能为空');
      return null;
    }
    final allowed = kTargetFields[target] ?? const <String>{};
    if (!allowed.contains(name)) {
      c.bad(
        RuleErrorCode.ruleParse,
        '$path/name',
        '未知字段「$name」',
        hint: '${target.name} 格式可用字段：${allowed.join(', ')}',
        field: name,
      );
      return null;
    }

    final rawLabel = _str(c, m, 'label', path);
    // 没写 label 就用内核的字段中文名兜底，保证错误文案始终是人话
    final label = rawLabel.isNotEmpty
        ? rawLabel
        : (kTargetLabels[target]?[name] ?? name);

    final from = <String>[];
    final fromRaw = m['from'];
    if (fromRaw != null) {
      if (fromRaw is! List) {
        c.bad(RuleErrorCode.ruleParse, '$path/from', 'from 必须是字符串数组');
      } else if (fromRaw.length > kMaxAliasesPerField) {
        c.bad(
          RuleErrorCode.ruleLimit,
          '$path/from',
          '别名数 ${fromRaw.length} 超过上限 $kMaxAliasesPerField',
        );
      } else {
        for (var i = 0; i < fromRaw.length; i++) {
          final a = fromRaw[i];
          if (a is! String) {
            c.bad(RuleErrorCode.ruleParse, '$path/from/$i', '列名必须是字符串');
            continue;
          }
          final t = a.trim();
          if (t.isNotEmpty && !from.contains(t)) from.add(t);
        }
      }
    }

    final required = _bool(c, m, 'required', path, dflt: false);

    final ops = <ValueOp>[];
    final opsRaw = m['ops'];
    if (opsRaw != null) {
      if (opsRaw is! List) {
        c.bad(RuleErrorCode.ruleParse, '$path/ops', 'ops 必须是数组');
      } else if (opsRaw.length > kMaxOpsPerField) {
        c.bad(
          RuleErrorCode.ruleLimit,
          '$path/ops',
          '算子数 ${opsRaw.length} 超过上限 $kMaxOpsPerField',
        );
      } else {
        for (var i = 0; i < opsRaw.length; i++) {
          final opath = '$path/ops/$i';
          final raw = opsRaw[i];
          if (raw is! Map<String, dynamic>) {
            c.bad(RuleErrorCode.ruleParse, opath, '算子必须是对象');
            continue;
          }
          final op = _op(c, raw, opath);
          if (op != null) ops.add(op);
        }
      }
    }

    return FieldSpec(
      name: name,
      label: label,
      from: from,
      required: required,
      ops: ops,
    );
  }

  static ValueOp? _op(_Ctx c, Map<String, dynamic> m, String path) {
    final kind = (m['op'] is String) ? (m['op'] as String).trim() : '';
    switch (kind) {
      case 'const':
        _checkKeys(c, m, path, const {'op', 'value'});
        return ConstOp(_str(c, m, 'value', path, dflt: ''));
      case 'default':
        _checkKeys(c, m, path, const {'op', 'value'});
        return DefaultOp(_str(c, m, 'value', path, dflt: ''));
      case 'map':
        _checkKeys(c, m, path, const {'op', 'values', 'ignoreCase', 'onUnknown'});
        final raw = m['values'];
        if (raw is! Map<String, dynamic> || raw.isEmpty) {
          c.bad(RuleErrorCode.ruleParse, '$path/values', 'values 必须是非空对象');
          return null;
        }
        if (raw.length > kMaxMapEntries) {
          c.bad(
            RuleErrorCode.ruleLimit,
            '$path/values',
            '映射项 ${raw.length} 超过上限 $kMaxMapEntries',
          );
          return null;
        }
        final values = <String, String>{};
        for (final e in raw.entries) {
          final v = e.value;
          if (v is! String) {
            c.bad(
              RuleErrorCode.ruleParse,
              '$path/values',
              '映射「${e.key}」的值必须是字符串',
            );
            return null;
          }
          values[e.key.trim()] = v;
        }
        final onUnknownRaw = _str(c, m, 'onUnknown', path, dflt: 'keep');
        final onUnknown = switch (onUnknownRaw.trim()) {
          'keep' || '' => MapOnUnknown.keep,
          'error' => MapOnUnknown.error,
          _ => null,
        };
        if (onUnknown == null) {
          c.bad(
            RuleErrorCode.ruleParse,
            '$path/onUnknown',
            'onUnknown「$onUnknownRaw」无效（只能是 keep 或 error）',
          );
          return null;
        }
        return MapOp(
          values,
          ignoreCase: _bool(c, m, 'ignoreCase', path, dflt: false),
          onUnknown: onUnknown,
        );
      case 'regex':
        _checkKeys(c, m, path,
            const {'op', 'pattern', 'extract', 'group', 'example'});
        final pattern = _str(c, m, 'pattern', path, dflt: '');
        if (pattern.isEmpty) {
          c.bad(RuleErrorCode.ruleParse, '$path/pattern', 'pattern 不能为空');
          return null;
        }
        if (pattern.length > kMaxRegexLength) {
          c.bad(
            RuleErrorCode.ruleLimit,
            '$path/pattern',
            '正则长度 ${pattern.length} 超过上限 $kMaxRegexLength',
            hint: '别在规则里写复杂正则，把判断留给内核',
          );
          return null;
        }
        RegExp re;
        try {
          re = RegExp(pattern);
        } on FormatException catch (e) {
          c.bad(
            RuleErrorCode.ruleParse,
            '$path/pattern',
            '正则不合法：${e.message}',
            hint: r'JSON 里的反斜杠要写两次，例如 "\\d+"',
          );
          return null;
        }
        return RegexOp(
          pattern,
          regex: re,
          extract: _bool(c, m, 'extract', path, dflt: false),
          group: _int(c, m, 'group', path, dflt: 1),
          example: _str(c, m, 'example', path),
        );
      default:
        c.bad(
          RuleErrorCode.ruleUnknownOp,
          '$path/op',
          '未知算子「$kind」',
          hint: '可用算子：const / default / map / regex',
        );
        return null;
    }
  }

  static CheckSpec? _check(
    _Ctx c,
    Map<String, dynamic> m,
    String path,
    List<FieldSpec> fields,
  ) {
    _checkKeys(c, m, path, const {'op', 'left', 'right', 'anyOf', 'message'});
    final kindName = _str(c, m, 'op', path, dflt: '').trim();
    void mustField(String name, String key) {
      if (!fields.any((f) => f.name == name)) {
        c.bad(
          RuleErrorCode.ruleParse,
          '$path/$key',
          '检查引用了未声明的字段「$name」',
        );
      }
    }

    switch (kindName) {
      case 'gte':
        final left = _str(c, m, 'left', path, dflt: '').trim();
        final right = _str(c, m, 'right', path, dflt: '').trim();
        if (left.isEmpty || right.isEmpty) {
          c.bad(RuleErrorCode.ruleParse, path, 'gte 检查需要 left 与 right');
          return null;
        }
        mustField(left, 'left');
        mustField(right, 'right');
        return CheckSpec(
          kind: CheckKind.gte,
          left: left,
          right: right,
          message: _str(c, m, 'message', path,
              dflt: '{left} 不能小于 {right}'),
        );
      case 'requireAny':
        final raw = m['anyOf'];
        if (raw is! List || raw.isEmpty || raw.any((x) => x is! String)) {
          c.bad(
            RuleErrorCode.ruleParse,
            '$path/anyOf',
            'anyOf 必须是非空字符串数组',
          );
          return null;
        }
        final names = raw.cast<String>().map((s) => s.trim()).toList();
        for (final n in names) {
          mustField(n, 'anyOf');
        }
        return CheckSpec(
          kind: CheckKind.requireAny,
          anyOf: names,
          message: _str(c, m, 'message', path, dflt: '至少填写一项'),
        );
      default:
        c.bad(
          RuleErrorCode.ruleParse,
          '$path/op',
          '未知检查「$kindName」',
          hint: '可用检查：gte / requireAny',
        );
        return null;
    }
  }

  static SplitSpec _split(_Ctx c, Object? raw, String path) {
    if (raw == null) return const SplitSpec();
    if (raw is! Map<String, dynamic>) {
      c.bad(RuleErrorCode.ruleParse, path, 'split 必须是对象');
      return const SplitSpec();
    }
    _checkKeys(c, raw, path, const {'header', 'comment', 'delimiter'});
    final header = _bool(c, raw, 'header', path, dflt: true);
    if (!header) {
      // 没有表头就没法按列名取列（detect 也永远不可能命中）——
      // 与其让作者得到一句"表头无法识别"，不如在加载期直接说清楚。
      c.bad(
        RuleErrorCode.ruleParse,
        '$path/header',
        '暂不支持 header:false（本内核只按列名取列）',
        hint: '给输入补一行表头，或用 header:true 让第一行当表头',
      );
    }
    final delimiter = _str(c, raw, 'delimiter', path, dflt: 'auto').trim();
    const allowed = {'auto', ',', '\t', ';', '|'};
    if (!allowed.contains(delimiter)) {
      c.bad(
        RuleErrorCode.ruleParse,
        '$path/delimiter',
        'delimiter「$delimiter」无效',
        hint: r'可用：auto / "," / "\t" / ";" / "|"',
      );
    }
    return SplitSpec(
      header: header,
      comment: _str(c, raw, 'comment', path, dflt: '#'),
      delimiter: allowed.contains(delimiter) ? delimiter : 'auto',
    );
  }

  // ---------------- 小工具 ----------------

  static void _checkKeys(
    _Ctx c,
    Map<String, dynamic> m,
    String path,
    Set<String> allowed,
  ) {
    for (final k in m.keys) {
      if (allowed.contains(k)) continue;
      c.bad(
        RuleErrorCode.ruleUnknownKey,
        '$path/$k',
        '未知键「$k」',
        hint: '可用键：${allowed.join(', ')}',
      );
    }
  }

  static String _str(
    _Ctx c,
    Map<String, dynamic> m,
    String key,
    String path, {
    String dflt = '',
  }) {
    final v = m[key];
    if (v == null) return dflt;
    if (v is String) return v;
    c.bad(RuleErrorCode.ruleParse, '$path/$key', '「$key」必须是字符串');
    return dflt;
  }

  static bool _bool(
    _Ctx c,
    Map<String, dynamic> m,
    String key,
    String path, {
    bool dflt = false,
  }) {
    final v = m[key];
    if (v == null) return dflt;
    if (v is bool) return v;
    c.bad(RuleErrorCode.ruleParse, '$path/$key', '「$key」必须是 true/false');
    return dflt;
  }

  static int _int(
    _Ctx c,
    Map<String, dynamic> m,
    String key,
    String path, {
    int dflt = 0,
  }) {
    final v = m[key];
    if (v == null) return dflt;
    if (v is int) return v;
    c.bad(RuleErrorCode.ruleParse, '$path/$key', '「$key」必须是整数');
    return dflt;
  }
}

class _Ctx {
  _Ctx(this.errors);
  final List<RuleError> errors;
  String ruleId = '';

  bool get ok => errors.isEmpty;

  void bad(
    String code,
    String path,
    String message, {
    String hint = '',
    String field = '',
  }) {
    errors.add(RuleError(
      code: code,
      ruleId: ruleId,
      path: path,
      message: message,
      hint: hint,
      field: field,
    ));
  }
}
