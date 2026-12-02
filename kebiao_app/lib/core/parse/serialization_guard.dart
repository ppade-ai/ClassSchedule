/// 序列化守卫：模型 → 标准行时，保证这一行**一定能被读回来**
///
/// 起因（实测）：课程名里带一个 `|` → 写出 14 字段 → 解析器判定字段数不符 →
/// 读回 null → 下次保存这门课就永久消失。用户只输入了一个字符。
///
/// 两道检查：
/// 1. 字段级：明确拒绝 `|`、换行、NUL，并指出是哪个字段（给用户可执行的提示）
/// 2. 行级：序列化后用解析器自己读一遍，读不回就拒绝写入（以后加字段也自动生效）
library;

import '../model/base_course.dart';
import '../model/exam_note.dart';
import '../model/patch.dart';
import '../model/schedule.dart' show kPeriodCount;
import '../store/store_error.dart';
import '../validate/validator.dart' show kMaxLineLength;
import 'base_parser.dart';
import 'exam_parser.dart';
import 'patch_parser.dart';

/// 会破坏 `|` 分隔结构的字符
const List<String> _forbidden = ['|', '\n', '\r', '\u0000'];

/// 节次必须落在网格行范围内：越界的数据写得进去、渲染时却会越界崩
void _checkPeriods(String label, int startPeriod, int endPeriod) {
  if (startPeriod < 1 || startPeriod > kPeriodCount) {
    throw StoreException('「$label」起始节次 $startPeriod 超出 1-$kPeriodCount，已拒绝保存');
  }
  if (endPeriod < 1 || endPeriod > kPeriodCount) {
    throw StoreException('「$label」结束节次 $endPeriod 超出 1-$kPeriodCount，已拒绝保存');
  }
}

/// 单行长度上限：载入时按「行长超限」整份拒绝并锁只读，
/// 所以写盘前必须先拦住——否则会出现"App 自己写出自己读不回来的文件"。
void _checkLineLength(String line, String what) {
  if (line.length <= kMaxLineLength) return;
  throw StoreException(
    '$what写成一行共 ${line.length} 字符，超过单行上限 $kMaxLineLength，'
    '读回来会被判超长。请缩短备注/教师/教室等长文本后再保存',
  );
}

/// 基础课 → 标准行（带守卫）
String safeBaseLine(BaseCourse c) {
  _check('课程名称', c.name);
  _check('教师', c.teacher);
  _check('教室', c.room);
  _check('颜色', c.color);
  _check('备注', c.remark);
  _checkPeriods('课程「${c.name}」', c.startPeriod, c.endPeriod);

  final line = baseCourseToLine(c);
  _checkLineLength(line, '课程「${c.name}」');
  // 严格往返：不但要读得回来，而且要**零问题**地读回来。
  // 否则会出现「写进去了、载入时却被判非法行隔离」的自相矛盾。
  final parsed = parseBaseLine(line);
  if (parsed.value == null || parsed.issues.isNotEmpty) {
    final why = parsed.issues.isEmpty ? '' : '：${parsed.issues.first.message}';
    throw StoreException('课程「${c.name}」写成文本后读不回来$why，已拒绝保存（避免把这行写坏）');
  }
  return line;
}

/// 补丁 → 标准行（带守卫）
String safePatchLine(Patch p) {
  _check('课程名称', p.name);
  _check('教师', p.teacher);
  _check('教室', p.room);
  _check('颜色', p.color);
  _check('定位值', p.locationValue);
  _check('备注', p.remark);
  _checkPeriods('补丁「${p.name}」', p.startPeriod, p.endPeriod);

  final line = patchToLine(p);
  _checkLineLength(line, '补丁「${p.name}」');
  final parsed = parsePatchLine(line);
  if (parsed.value == null || parsed.issues.isNotEmpty) {
    final why = parsed.issues.isEmpty ? '' : '：${parsed.issues.first.message}';
    throw StoreException('补丁「${p.name}」写成文本后读不回来$why，已拒绝保存（避免把这行写坏）');
  }
  return line;
}

/// 考试便签 → 标准行（带守卫）
String safeExamLine(ExamNote e) {
  _check('科目', e.subject);
  _check('地点', e.place);
  _check('备注', e.remark);
  _check('开始时间', e.startTime);
  _check('结束时间', e.endTime);

  final line = examToLine(e);
  _checkLineLength(line, '便签「${e.subject}」');
  final parsed = parseExamLine(line);
  if (parsed.value == null || parsed.issues.isNotEmpty) {
    final why = parsed.issues.isEmpty ? '' : '：${parsed.issues.first.message}';
    throw StoreException('便签「${e.subject}」写成文本后读不回来$why，已拒绝保存');
  }
  return line;
}

void _check(String label, String value) {
  for (final ch in _forbidden) {
    if (!value.contains(ch)) continue;
    final shown = switch (ch) {
      '\n' => '换行',
      '\r' => '回车',
      '\u0000' => '空字符',
      _ => ch,
    };
    throw StoreException('「$label」里有不能保存的字符「$shown」，请改用全角「｜」或删掉换行后再保存');
  }
}
