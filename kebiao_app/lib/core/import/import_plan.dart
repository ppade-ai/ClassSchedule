/// 导入计划：把「解析出来的行」和「已有的数据」比一遍，分成三类
///
/// 为什么要有这一步：以前批量粘贴是"解析完直接写"。同一份 AI 输出被粘两次，
/// 课表里就出现两份一模一样的课；两门不同课撞在同一格也没有任何提示。
/// 现在先做计划、让用户看一眼再写：
/// - **新增**：确实是要加的
/// - **重复**：与已有课程逐字段相同（或批内重复）→ 直接跳过
/// - **冲突**：内容不同但占同一格（同星期、节次重叠、周次有交集）→ 默认照加，可取消
library;

import '../model/base_course.dart';
import '../model/patch.dart';
import '../model/enums.dart';

/// 课程指纹：判断"是不是同一门课"的稳定标识
///
/// 不含 `id`（每次导入都会重新发号），含全部可选字段（改过备注/颜色就是另一条）。
String baseFingerprint(BaseCourse c) => [
      c.name,
      c.type?.symbol ?? '',
      c.teacher,
      c.room,
      c.weekday,
      c.startPeriod,
      c.endPeriod,
      c.startWeek,
      c.endWeek,
      c.weekType.code,
      c.color,
      c.remark,
    ].join('\u0001');

/// 补丁指纹（含定位与动作：同内容但换个周就是另一条补丁）
String patchFingerprint(Patch p) => [
      p.locationType.code,
      p.locationValue,
      p.weekday,
      p.startPeriod,
      p.endPeriod,
      p.weekType.code,
      p.action.code,
      p.name,
      p.type?.symbol ?? '',
      p.teacher,
      p.room,
      p.color,
      p.expireDate,
      p.remark,
    ].join('\u0001');

class ImportPlan<T> {
  /// 确实要新增的
  final List<T> fresh;

  /// 与已有数据完全相同（或批内重复）→ 跳过
  final List<T> duplicates;

  /// 与已有课程占用同一格（仅课程有这个概念）
  final List<T> conflicts;

  const ImportPlan({
    required this.fresh,
    required this.duplicates,
    required this.conflicts,
  });

  bool get isEmpty => fresh.isEmpty && duplicates.isEmpty && conflicts.isEmpty;

  /// 默认会写多少条（新增 + 冲突）
  int get writeCount => fresh.length + conflicts.length;

  /// 会写入的列表
  List<T> selection({bool includeConflicts = true}) =>
      [...fresh, if (includeConflicts) ...conflicts];
}

/// 课程导入计划
///
/// [existing] 传"现有的全部课程"（追加场景）；覆盖写入时传空列表，
/// 但仍会做批内去重。
ImportPlan<BaseCourse> planBaseCourses(
  List<BaseCourse> incoming,
  List<BaseCourse> existing,
) {
  final existingFp = {for (final c in existing) baseFingerprint(c)};
  final seen = <String>{};
  final fresh = <BaseCourse>[];
  final duplicates = <BaseCourse>[];
  final conflicts = <BaseCourse>[];

  for (final c in incoming) {
    final fp = baseFingerprint(c);
    if (existingFp.contains(fp) || !seen.add(fp)) {
      duplicates.add(c);
      continue;
    }
    final clash = existing.any((e) => cellClash(e, c)) ||
        fresh.any((e) => cellClash(e, c));
    (clash ? conflicts : fresh).add(c);
  }

  return ImportPlan(fresh: fresh, duplicates: duplicates, conflicts: conflicts);
}

/// 补丁导入计划：只去重（补丁本来就是"覆盖某格"，不存在冲突概念）
ImportPlan<Patch> planPatches(List<Patch> incoming, List<Patch> existing) {
  final existingFp = {for (final p in existing) patchFingerprint(p)};
  final seen = <String>{};
  final fresh = <Patch>[];
  final duplicates = <Patch>[];

  for (final p in incoming) {
    final fp = patchFingerprint(p);
    if (existingFp.contains(fp) || !seen.add(fp)) {
      duplicates.add(p);
      continue;
    }
    fresh.add(p);
  }

  return ImportPlan(fresh: fresh, duplicates: duplicates, conflicts: const []);
}

/// 两门课是否占同一格：同星期 + 节次重叠 + 周次有交集 + 单双周相容
bool cellClash(BaseCourse a, BaseCourse b) {
  if (a.weekday != b.weekday) return false;
  if (a.endPeriod < b.startPeriod || b.endPeriod < a.startPeriod) return false;
  if (a.endWeek < b.startWeek || b.endWeek < a.startWeek) return false;
  return _weekTypesOverlap(a.weekType, b.weekType);
}

bool _weekTypesOverlap(WeekType a, WeekType b) {
  if (a == WeekType.every || b == WeekType.every) return true;
  return a == b; // 单周 vs 双周 永不重叠
}
