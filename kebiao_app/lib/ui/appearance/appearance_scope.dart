/// 外观作用域：把当前生效的 [Appearance] 送到整棵树的任意位置
///
/// 为什么用 InheritedWidget 而不是层层传参：卡片在 `DynamicGrid` 深处，
/// 一路传参会污染十几个构造器；而外观本来就是"全局上下文"。
library;

import 'package:flutter/material.dart';

import '../../core/appearance/appearance.dart';

class AppearanceScope extends InheritedWidget {
  final Appearance value;

  const AppearanceScope({
    super.key,
    required this.value,
    required super.child,
  });

  /// 没有 scope 时退回默认外观（测试里单独 pump 组件也能跑）
  static Appearance of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>()?.value ??
      Appearance.fallback;

  @override
  bool updateShouldNotify(AppearanceScope oldWidget) =>
      !identical(oldWidget.value, value);
}

/// 按外观生成主题（种子色 + 深浅色）
ThemeData appearanceTheme(Appearance a, Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: Color(a.resolvedSeed),
    brightness: brightness,
  );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    // 有背景图时让页面底色透明，否则图被 Scaffold 盖住
    scaffoldBackgroundColor: a.hasBackground
        ? Colors.transparent
        : scheme.surface,
  );
}

ThemeMode appearanceThemeMode(Appearance a) => switch (a.mode) {
      AppearanceMode.system => ThemeMode.system,
      AppearanceMode.light => ThemeMode.light,
      AppearanceMode.dark => ThemeMode.dark,
    };

/// 背景层：整张图 + 一层压暗（保证文字可读）
class AppearanceBackground extends StatelessWidget {
  final Appearance a;
  final Widget child;

  const AppearanceBackground({
    super.key,
    required this.a,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (!a.hasBackground) return child;
    final fit = switch (a.fit) {
      AppearanceFit.cover => BoxFit.cover,
      AppearanceFit.contain => BoxFit.contain,
      AppearanceFit.fill => BoxFit.fill,
    };
    return Stack(
      fit: StackFit.expand,
      children: [
        // 动图（GIF/WebP）用 Flutter 内置 Image 就能播，不需要额外包
        IgnorePointer(
          child: Opacity(
            opacity: a.imageOpacity.clamp(0.0, 1.0),
            child: Image.memory(
              a.image!,
              fit: fit,
              gaplessPlayback: true,
              // 背景图不该被读屏念出来
              excludeFromSemantics: true,
            ),
          ),
        ),
        if (a.dim > 0)
          IgnorePointer(
            child: ColoredBox(
              color: Colors.black.withValues(alpha: a.dim.clamp(0.0, 1.0)),
            ),
          ),
        child,
      ],
    );
  }
}
