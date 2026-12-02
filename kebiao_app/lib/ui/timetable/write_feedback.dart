/// 写盘结果反馈：**只有真的写进磁盘才说「已保存」**
///
/// 以前每个入口都无条件 `showSnackBar('已保存')`，而 controller 的写操作
/// 失败时只把原因放进 `storageError`。于是只读保护、磁盘写满这些真实场景下，
/// 界面一口咬定保存成功，用户永远不知道课表没变——这比报错更糟。
library;

import 'package:flutter/material.dart';

import 'timetable_controller.dart';

/// 成功弹 [okText]，失败弹真实原因（并留在 controller 上供横幅显示）
void showWriteResult(
  BuildContext context,
  TimetableController c,
  String okText,
) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final err = c.storageError;
  messenger.showSnackBar(
    SnackBar(
      content: Text(err == null ? okText : '未保存：$err'),
      duration: Duration(seconds: err == null ? 3 : 6),
    ),
  );
}
