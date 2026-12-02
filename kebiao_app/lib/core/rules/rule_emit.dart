/// `emit` 阶段：把「已变形的字段值」交给内核现有序列化器，产出标准行。
///
/// 这里是**字段合法性的唯一出处**：类型/范围/枚举/跨字段关系全部由内核按目标
/// 格式强制，规则只是描述「值从哪来、怎么变形」，因此写坏的规则也产不出非法行。
/// 同时刻意复用 base_parser / patch_parser 的序列化器，避免第二套格式真相。
library;

import '../model/base_course.dart';
import '../model/enums.dart';
import '../model/patch.dart';
import '../model/schedule.dart' show kPeriodCount;
import '../parse/date_utils.dart' show formatDate, parseFlexibleDate;
import '../parse/serialization_guard.dart' show safeBaseLine, safePatchLine;
import '../store/store_error.dart';
import '../validate/validator.dart' show kMaxNameLength;
import 'rule_error.dart';
import 'rule_spec.dart';

/// 每个目标格式认识的字段名（其它一律在加载期报错）
const Map<ImportTarget, Set<String>> kTargetFields = {
  ImportTarget.base: {
    'name', 'type', 'teacher', 'room', 'weekday',
    'startPeriod', 'endPeriod', 'startWeek', 'endWeek',
    'weekType', 'color', 'remark',
  },
  ImportTarget.patch: {
    'locationType', 'locationValue', 'weekday', 'startPeriod', 'endPeriod',
    'weekType', 'action', 'name', 'type', 'teacher', 'room',
    'color', 'expireDate', 'remark',
  },
};

/// 字段的中文名（规则没写 label 时用它，保证错误文案始终是人话）
const Map<ImportTarget, Map<String, String>> kTargetLabels = {
  ImportTarget.base: {
    'name': '课程名称',
    'type': '类型',
    'teacher': '教师',
    'room': '教室',
    'weekday': '星期',
    'startPeriod': '起始节',
    'endPeriod': '结束节',
    'startWeek': '起始周',
    'endWeek': '结束周',
    'weekType': '周类型',
    'color': '颜色',
    'remark': '备注',
  },
  ImportTarget.patch: {
    'locationType': '定位类型',
    'locationValue': '定位值',
    'weekday': '星期',
    'startPeriod': '起始节',
    'endPeriod': '结束节',
    'weekType': '周类型',
    'action': '操作',
    'name': '课程名称',
    'type': '类型',
    'teacher': '教师',
    'room': '教室',
    'color': '颜色',
    'expireDate': '过期日期',
    'remark': '备注',
  },
};

/// 每条规则必须显式声明的字段（否则规则永远产不出合法行，加载期就拦掉）
const Map<ImportTarget, Set<String>> kTargetRequiredFields = {
  ImportTarget.base: {
    'name', 'type', 'teacher', 'room', 'weekday',
    'startPeriod', 'endPeriod', 'startWeek', 'endWeek',
  },
  ImportTarget.patch: {
    'locationType', 'locationValue', 'weekday', 'startPeriod', 'endPeriod',
    'action', 'name', 'teacher', 'room',
  },
};

class EmitResult {
  final String? line;
  final RuleError? error;

  const EmitResult.ok(this.line) : error = null;
  const EmitResult.bad(this.error) : line = null;
}

final RegExp _colorRe = RegExp(r'^#[0-9a-fA-F]{6}$');

/// 内部异常：字段不合法时立刻中断本行（只影响这一行）
class _Bad implements Exception {
  const _Bad(this.field, this.message);
  final String field;
  final String message;
}

Never _fail(String field, String message) => throw _Bad(field, message);

/// 由字段表产出标准行
EmitResult emitStandardLine(
  ImportTarget target,
  Map<String, String> v, {
  String ruleId = '',
  int line = 0,
}) {
  try {
    final out = switch (target) {
      ImportTarget.base => _base(v),
      ImportTarget.patch => _patch(v),
      ImportTarget.unknown => _fail('target', '未识别的目标格式'),
    };
    return EmitResult.ok(out);
  } on _Bad catch (e) {
    return EmitResult.bad(RuleError(
      code: RuleErrorCode.fieldInvalid,
      ruleId: ruleId,
      line: line,
      field: e.field,
      message: e.message,
      hint: '只跳过这一行，其它行照常转换',
    ));
  } on StoreException catch (e) {
    // 走序列化守卫时才会到这里：单元格里带 `|`/换行，或者整行超长。
    // 以前 emit 直接调 baseCourseToLine，会造出 14 字段的"标准行"，
    // 一直等到用户点「应用」才报"字段数应为 13，实际 14"，指不到真正的字符。
    return EmitResult.bad(RuleError(
      code: RuleErrorCode.fieldInvalid,
      ruleId: ruleId,
      line: line,
      message: e.message,
      hint: '只跳过这一行，其它行照常转换',
    ));
  }
}

// ---------------- 基础课（13 字段） ----------------

String _base(Map<String, String> v) {
  final name = (v['name'] ?? '').trim();
  if (name.isEmpty) _fail('name', '课程名称不能为空');
  if (name.length > kMaxNameLength) {
    _fail('name', '课程名称超长（${name.length} > $kMaxNameLength 字符）');
  }

  final symbol = (v['type'] ?? '').trim();
  final type = courseTypeFromSymbol(symbol);
  if (type == null) _fail('type', '类型「$symbol」无效（应为 ☆/★/○/●）');

  final teacher = (v['teacher'] ?? '').trim();
  final room = (v['room'] ?? '').trim();
  if (teacher.isEmpty && room.isEmpty) {
    _fail('teacher', '教师与教室至少填写一项');
  }

  final weekday = _intOf(v, 'weekday', '星期', 1, 7);
  final startPeriod = _intOf(v, 'startPeriod', '起始节', 1, kPeriodCount);
  final endPeriod = _intOf(v, 'endPeriod', '结束节', 1, kPeriodCount);
  if (endPeriod < startPeriod) {
    _fail('endPeriod', '结束节「$endPeriod」无效（应 ≥ 起始节）');
  }
  final startWeek = _intOf(v, 'startWeek', '起始周', 1, 60);
  final endWeek = _intOf(v, 'endWeek', '结束周', 1, 60);
  if (endWeek < startWeek) {
    _fail('endWeek', '结束周「$endWeek」无效（应 ≥ 起始周）');
  }

  final weekTypeCode = (v['weekType'] ?? '').trim();
  final weekType = weekTypeFromCode(weekTypeCode);
  if (weekType == null) {
    _fail('weekType', '周类型「$weekTypeCode」无效（应为 空/单/双）');
  }

  final color = (v['color'] ?? '').trim();
  if (color.isNotEmpty && !_colorRe.hasMatch(color)) {
    _fail('color', '颜色「$color」无效（应为 #RRGGBB）');
  }

  return safeBaseLine(BaseCourse(
    name: name,
    type: type,
    teacher: teacher,
    room: room,
    weekday: weekday,
    startPeriod: startPeriod,
    endPeriod: endPeriod,
    startWeek: startWeek,
    endWeek: endWeek,
    weekType: weekType,
    color: color,
    remark: (v['remark'] ?? '').trim(),
  ));
}

// ---------------- 调课/临时课（15 字段） ----------------

String _patch(Map<String, String> v) {
  final locationCode = (v['locationType'] ?? '').trim();
  final locationType = patchLocationTypeFromCode(locationCode);
  if (locationType == null) {
    _fail('locationType', '定位类型「$locationCode」无效（应为 exactDate/weekOffset）');
  }

  final rawLocation = (v['locationValue'] ?? '').trim();
  if (rawLocation.isEmpty) _fail('locationValue', '定位值不能为空（周号或日期）');

  // 日期统一标准化成 YYYY-MM-DD（标准格式与后续匹配都只认这一种）
  var locationValue = rawLocation;
  if (locationType == PatchLocationType.exactDate) {
    final d = parseFlexibleDate(rawLocation);
    if (d == null) _fail('locationValue', '精确日期「$rawLocation」无效或非法（如 2月30日）');
    locationValue = formatDate(d);
  } else {
    final w = int.tryParse(rawLocation);
    if (w == null || w < 1 || w > 60) {
      _fail('locationValue', '周序号「$rawLocation」无效（应为 1-60）');
    }
    locationValue = w.toString();
  }

  final actionCode = (v['action'] ?? '').trim();
  final action = patchActionFromCode(actionCode);
  if (action == null) {
    _fail('action', '操作「$actionCode」无效（应为 add/replace/remove/modify）');
  }
  final isRemove = action == PatchAction.remove;

  final weekday = _intOf(v, 'weekday', '星期', 1, 7);
  final startPeriod = _intOf(v, 'startPeriod', '起始节', 1, kPeriodCount);
  final endPeriod = _intOf(v, 'endPeriod', '结束节', 1, kPeriodCount);
  if (endPeriod < startPeriod) {
    _fail('endPeriod', '节次区间无效（结束节应 ≥ 起始节）');
  }

  final weekTypeCode = (v['weekType'] ?? '').trim();
  final weekType = weekTypeFromCode(weekTypeCode);
  if (weekType == null) {
    _fail('weekType', '周类型「$weekTypeCode」无效（应为 空/单/双）');
  }

  final symbol = (v['type'] ?? '').trim();
  final type = symbol.isEmpty ? null : courseTypeFromSymbol(symbol);
  if (symbol.isNotEmpty && type == null) {
    _fail('type', '类型「$symbol」无效（应为 ☆/★/○/●）');
  }

  final name = (v['name'] ?? '').trim();
  if (!isRemove && name.isEmpty) {
    _fail('name', '课程名称不能为空（remove 除外）');
  }
  if (name.length > kMaxNameLength) {
    _fail('name', '课程名称超长（${name.length} > $kMaxNameLength 字符）');
  }

  final teacher = (v['teacher'] ?? '').trim();
  final room = (v['room'] ?? '').trim();
  if (!isRemove && teacher.isEmpty && room.isEmpty) {
    _fail('teacher', '教师与教室至少填写一项');
  }

  final color = (v['color'] ?? '').trim();
  if (color.isNotEmpty && !_colorRe.hasMatch(color)) {
    _fail('color', '颜色「$color」无效（应为 #RRGGBB）');
  }

  final rawExpire = (v['expireDate'] ?? '').trim();
  var expireDate = '';
  if (rawExpire.isNotEmpty) {
    final d = parseFlexibleDate(rawExpire);
    if (d == null) _fail('expireDate', '过期日期「$rawExpire」无效或非法');
    expireDate = formatDate(d);
  }

  return safePatchLine(Patch(
    locationType: locationType,
    locationValue: locationValue,
    weekday: weekday,
    startPeriod: startPeriod,
    endPeriod: endPeriod,
    weekType: weekType,
    action: action,
    name: name,
    type: type,
    teacher: teacher,
    room: room,
    color: color,
    expireDate: expireDate,
    remark: (v['remark'] ?? '').trim(),
  ));
}

int _intOf(Map<String, String> v, String field, String label, int min, int max) {
  final raw = (v[field] ?? '').trim();
  final n = int.tryParse(raw);
  if (n == null || n < min || n > max) {
    _fail(field, '$label「$raw」无效（应为 $min-$max）');
  }
  return n;
}
