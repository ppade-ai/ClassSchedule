/// 「学习」Tab：本周概览
///
/// 以前这是个占位页（"学习功能（插件预留）"），1.0 里挂着空页面不像成品。
/// 这里先用**已有数据**做一件有用的事：本周几门课、今天还剩哪节、最近的考试。
/// 不需要任何新存储、不联网、不碰课表数据。
library;

import 'package:flutter/material.dart';

import '../core/model/exam_note.dart';
import '../core/model/week_course.dart';
import 'timetable/timetable_controller.dart';

class StudyTab extends StatelessWidget {
  final TimetableController controller;

  const StudyTab({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          if (!controller.loaded) {
            return const Center(
              child: CircularProgressIndicator(semanticsLabel: '正在加载'),
            );
          }
          final now = DateTime.now();
          final todayWeek = controller.weekEngine.currentWeek(now);
          final viewWeek = todayWeek ?? controller.week;

          final weekCourses =
              controller.coursesOf(viewWeek).where((c) => !c.inactive).toList();
          final names = weekCourses.map((c) => c.name).toSet();

          final todayCourses = todayWeek == null
              ? const <WeekCourse>[]
              : weekCourses.where((c) => c.weekday == now.weekday).toList();

          final next = _nextCourse(todayCourses, now);

          final upcoming = controller.examsByDate
              .where((e) => e.daysFrom(now) >= 0)
              .toList();
          final nextExam = upcoming.isEmpty ? null : upcoming.first;

          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Text(
                '本周概览${todayWeek == null ? '（今天不在学期内）' : ' · 第$viewWeek周'}',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _Stat(
                      value: '${names.length}',
                      label: '门课',
                      icon: Icons.menu_book_outlined,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _Stat(
                      value: '${weekCourses.length}',
                      label: '节课',
                      icon: Icons.view_week_outlined,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _Stat(
                      value: '${todayCourses.length}',
                      label: '今天',
                      icon: Icons.today_outlined,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Icon(Icons.play_circle_outline,
                          size: 20, color: Colors.grey.shade600),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          next == null
                              ? (todayWeek == null
                                  ? '今天不在学期内'
                                  : '今天的课已经上完了')
                              : '下一节 ${_timeOf(next)} ${next.name}'
                                  '${next.room.isEmpty ? '' : '（${next.room}）'}',
                          style: const TextStyle(fontSize: 13.5, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Icon(Icons.event_outlined,
                          size: 20, color: Colors.grey.shade600),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          nextExam == null
                              ? '没有将来的考试/便签'
                              : _examLine(nextExam, now),
                          style: const TextStyle(fontSize: 13.5, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (weekCourses.isEmpty) ...[
                const SizedBox(height: 20),
                Text(
                  '这一周还没有课。去「课表 → 更多 → 批量文本编辑」粘贴表格，'
                  '或在「我的 → 导入规则（插件）」装一个你学校的规则。',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: Colors.grey.shade700,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  /// 今天还没结束的那节课（按开始时间最早）
  WeekCourse? _nextCourse(List<WeekCourse> today, DateTime now) {
    final nowMin = now.hour * 60 + now.minute;
    WeekCourse? best;
    int? bestStart;
    for (final c in today) {
      final start = _startMinutes(c);
      if (start == null || start <= nowMin) continue;
      if (bestStart == null || start < bestStart) {
        bestStart = start;
        best = c;
      }
    }
    return best;
  }

  int? _startMinutes(WeekCourse c) {
    final times = controller.periodTimes;
    if (c.startPeriod < 1 || c.startPeriod > times.length) return null;
    return times[c.startPeriod - 1].startMinutes;
  }

  String _timeOf(WeekCourse c) {
    final times = controller.periodTimes;
    if (c.startPeriod < 1 || c.startPeriod > times.length) return '';
    return times[c.startPeriod - 1].start;
  }

  String _examLine(ExamNote e, DateTime now) {
    final days = e.daysFrom(now);
    final when = switch (days) {
      0 => '今天',
      1 => '明天',
      _ => '$days 天后',
    };
    final parts = [
      '${e.date.month}/${e.date.day} $when',
      e.subject,
      if (e.timeText.isNotEmpty) e.timeText,
      if (e.place.isNotEmpty) e.place,
    ];
    return parts.join(' · ');
  }
}

class _Stat extends StatelessWidget {
  final String value;
  final String label;
  final IconData icon;

  const _Stat({
    required this.value,
    required this.label,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) => Card(
        margin: EdgeInsets.zero,
        // 读屏：三个数字单独念没有意义，合成「本周 2 门课」
        child: Semantics(
          container: true,
          excludeSemantics: true,
          label: '本周 $value$label',
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              children: [
                Icon(icon, size: 18, color: Colors.grey.shade600),
                const SizedBox(height: 6),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  label,
                  style:
                      TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
                ),
              ],
            ),
          ),
        ),
      );
}
