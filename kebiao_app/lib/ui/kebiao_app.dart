/// App 根组件（主题 + 首页）
///
/// 为什么是 StatefulWidget：外观 mod 会改主题色/深浅色/背景，
/// 这些必须在 `MaterialApp` 之上生效，所以控制器（外观的唯一真相）提到这一层。
library;

import 'package:flutter/material.dart';

import 'appearance/appearance_scope.dart';
import 'home_shell.dart';
import 'timetable/timetable_controller.dart';

class KebiaoApp extends StatefulWidget {
  const KebiaoApp({super.key});

  @override
  State<KebiaoApp> createState() => _KebiaoAppState();
}

class _KebiaoAppState extends State<KebiaoApp> {
  final TimetableController _controller = TimetableController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final a = _controller.appearance;
        return AppearanceScope(
          value: a,
          child: MaterialApp(
            title: '课表',
            debugShowCheckedModeBanner: false,
            theme: appearanceTheme(a, Brightness.light),
            darkTheme: appearanceTheme(a, Brightness.dark),
            themeMode: appearanceThemeMode(a),
            home: HomeShell(controller: _controller),
          ),
        );
      },
    );
  }
}
