/// 周引擎：基准周一 + 周日期换算 + 回到本周
/// 第1周周一为基准（time_config.ini [term] 段配置）
library;

import '../parse/date_utils.dart' show addCalendarDays, daysBetweenCalendar;

class WeekRange {
  final DateTime monday;
  final DateTime sunday;

  const WeekRange(this.monday, this.sunday);

  bool contains(DateTime d) {
    final date = DateTime(d.year, d.month, d.day);
    return !date.isBefore(monday) && !date.isAfter(sunday);
  }
}

class WeekEngine {
  /// 第 1 周周一（构造时**归一化到那一周的周一**）
  final DateTime baseMonday;

  /// 学期总周数（钳在 1..60）
  final int totalWeeks;

  /// 两个防御：
  /// - `totalWeeks` 以前只有 `assert`，release 会被裁掉 → 配成 0 时翻周全部失效
  /// - `baseMonday` 以前原样使用：用户挑了周二当"第1周周一"，整周区间就变成周二~周一，
  ///   周一那天会算进上一周（课表列是对的，周次是错的）
  WeekEngine({required DateTime baseMonday, int totalWeeks = 20})
      : totalWeeks = totalWeeks < 1 ? 1 : (totalWeeks > 60 ? 60 : totalWeeks),
        baseMonday = mondayOfDate(baseMonday);

  /// 把任意日期归一化到它所在周的周一
  static DateTime mondayOfDate(DateTime d) =>
      DateTime(d.year, d.month, d.day - (d.weekday - 1));

  /// 第 [week] 周周一
  ///
  /// 用日历日进位而不是 `add(Duration(days:))`：后者在有夏令时的时区会偏移一天。
  DateTime mondayOf(int week) => addCalendarDays(baseMonday, (week - 1) * 7);

  /// 第 [week] 周周日
  DateTime sundayOf(int week) => addCalendarDays(mondayOf(week), 6);

  /// 第 [week] 周区间（周一~周日）
  WeekRange rangeOf(int week) => WeekRange(mondayOf(week), sundayOf(week));

  /// 现实日期 → 当前周序号；学期外（早于基准周一）返回 null
  int? currentWeek(DateTime today) {
    final diff = daysBetweenCalendar(today, baseMonday);
    if (diff < 0) return null;
    final w = diff ~/ 7 + 1;
    return w > totalWeeks ? null : w;
  }

  /// 周序号是否合法
  bool isValidWeek(int week) => week >= 1 && week <= totalWeeks;
}
