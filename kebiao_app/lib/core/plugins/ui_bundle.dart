/// 界面插件 `ui v1`：把"底部功能栏 / 页面组成 / 输出形式"变成数据
///
/// 三件事以前是写死的：
/// - 底部 4 个 Tab（文案、图标、顺序）→ `tabs`
/// - 课表页显示哪些区块 → `page`
/// - 「复制本周课程文本」长什么样 → `output`
///
/// 现在默认值来自内置插件 [kDefaultUiJson]，用户可以用 `ui.json` 覆盖；
/// **默认值逐字逐句等于原来的行为**（有用例锁定）。
library;

import 'dart:convert';

import 'package:flutter/material.dart' show IconData, Icons;

import '../expr/template.dart';
import '../validate/issues.dart';

const int kUiSchemaVersion = 1;

/// 允许作为 Tab 图标的名称（白名单：不认识就报错，避免"静默没图标"）
const Map<String, IconData> kTabIcons = {
  'event_note': Icons.event_note,
  'event_note_outlined': Icons.event_note_outlined,
  'grid_view': Icons.grid_view,
  'grid_view_outlined': Icons.grid_view_outlined,
  'school': Icons.school,
  'school_outlined': Icons.school_outlined,
  'person': Icons.person,
  'person_outline': Icons.person_outline,
  'calendar_month': Icons.calendar_month,
  'list': Icons.list,
  'bookmark': Icons.bookmark,
  'star': Icons.star,
  'today': Icons.today,
  'menu_book': Icons.menu_book,
  'table_chart': Icons.table_chart,
  'settings': Icons.settings,
  'home': Icons.home,
};

/// 允许的页面（内核实现，插件只能挑）
const Set<String> kUiPages = {'schedule', 'timetable', 'study', 'me'};

/// 输出模板可用的字段
const Set<String> kOutputKeys = {
  'week',
  'count',
  'totalWeeks',
  'index',
  'patch',
  'name',
  'teacher',
  'room',
  'color',
  'remark',
  'weekday',
  'start',
  'end',
};

class UiTab {
  final String page;
  final String label;
  final String icon;

  /// 选中态图标（可空 = 用同一个）
  final String? iconSelected;

  const UiTab({
    required this.page,
    required this.label,
    required this.icon,
    this.iconSelected,
  });

  IconData get iconData => kTabIcons[icon]!;
  IconData get selectedIconData => kTabIcons[iconSelected ?? icon]!;
}

class UiOutput {
  final List<TextTemplate> lines;
  final TextTemplate row;
  final String separator;

  const UiOutput({
    required this.lines,
    required this.row,
    required this.separator,
  });
}

class UiPage {
  final bool showTopBar;
  final bool showExamStrip;

  const UiPage({
    this.showTopBar = true,
    this.showExamStrip = true,
  });
}

class UiBundle {
  final String id;
  final String title;
  final List<UiTab> tabs;
  final UiOutput? output;
  final UiPage page;

  const UiBundle({
    this.id = 'ui.default',
    this.title = '默认界面',
    required this.tabs,
    this.output,
    this.page = const UiPage(),
  });

  /// 某个页面在 Tab 里的下标（不存在 = -1）
  int indexOfPage(String page) => tabs.indexWhere((t) => t.page == page);
}

class UiParseResult {
  final UiBundle? value;
  final List<Issue> issues;

  const UiParseResult(this.value, this.issues);

  bool get ok => value != null && issues.isEmpty;
}

/// 内置界面插件：**这就是 App 现在长这样的唯一出处**
const String kDefaultUiJson = '''
{
  "schema": 1,
  "id": "ui.default",
  "title": "默认界面",
  "tabs": [
    { "page": "schedule",  "label": "日程", "icon": "event_note_outlined", "iconSelected": "event_note" },
    { "page": "timetable", "label": "课表", "icon": "grid_view_outlined",  "iconSelected": "grid_view" },
    { "page": "study",     "label": "学习", "icon": "school_outlined",     "iconSelected": "school" },
    { "page": "me",        "label": "我的", "icon": "person_outline",      "iconSelected": "person" }
  ],
  "page": { "showTopBar": true, "showExamStrip": true },
  "output": {
    "weekText": {
      "lines": [
        "# 课表 · 第{week}周 补丁文本（共 {count} 条）",
        "# 定位类型|定位值|星期|起始节|结束节|周类型|操作|课程名称|类型|教师|教室|颜色|过期日期|备注|id"
      ],
      "row": "{patch}",
      "separator": "\\n"
    }
  }
}
''';

UiParseResult parseUi(String json) {
  final issues = <Issue>[];
  void bad(String m, {String field = '', String hint = ''}) =>
      issues.add(Issue(m, field: field, hint: hint));

  Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException catch (e) {
    bad('不是合法 JSON：${e.message}');
    return UiParseResult(null, issues);
  }
  if (decoded is! Map<String, dynamic>) {
    bad('顶层必须是对象 { }');
    return UiParseResult(null, issues);
  }

  void unknownKeys(Map<String, dynamic> m, Set<String> allowed, String path) {
    for (final k in m.keys) {
      if (!allowed.contains(k)) {
        bad('未知键「$k」', field: path, hint: '可用：${allowed.join(' / ')}');
      }
    }
  }

  unknownKeys(decoded, const {'schema', 'id', 'title', 'tabs', 'page', 'output'}, '');

  if (decoded['schema'] != kUiSchemaVersion) {
    bad('不支持的版本 ${decoded['schema']}（当前 $kUiSchemaVersion）', field: '/schema');
  }

  final id = decoded['id'] is String ? decoded['id'] as String : 'ui';
  final title = decoded['title'] is String ? decoded['title'] as String : id;

  // tabs
  final tabs = <UiTab>[];
  final rawTabs = decoded['tabs'];
  if (rawTabs == null) {
    bad('缺少 tabs（至少要有 1 个 Tab）', field: '/tabs');
  } else if (rawTabs is! List) {
    bad('tabs 必须是数组', field: '/tabs');
  } else {
    if (rawTabs.isEmpty) bad('tabs 不能为空', field: '/tabs');
    if (rawTabs.length > 5) bad('tabs 最多 5 个（现在 ${rawTabs.length} 个）', field: '/tabs');
    final seen = <String>{};
    for (var i = 0; i < rawTabs.length && i < 5; i++) {
      final t = rawTabs[i];
      final path = '/tabs/$i';
      if (t is! Map<String, dynamic>) {
        bad('每个 Tab 必须是对象', field: path);
        continue;
      }
      unknownKeys(t, const {'page', 'label', 'icon', 'iconSelected'}, path);
      final page = t['page'];
      if (page is! String || !kUiPages.contains(page)) {
        bad('page 必须是 ${kUiPages.join(' / ')}', field: '$path/page');
        continue;
      }
      if (!seen.add(page)) {
        bad('页面「$page」重复了', field: '$path/page');
        continue;
      }
      final label = t['label'];
      if (label is! String || label.trim().isEmpty || label.length > 8) {
        bad('label 必须是 1~8 个字', field: '$path/label');
        continue;
      }
      final icon = t['icon'];
      if (icon is! String || !kTabIcons.containsKey(icon)) {
        bad('图标「$icon」不在白名单里', field: '$path/icon',
            hint: '可用：${kTabIcons.keys.take(8).join(' / ')} …');
        continue;
      }
      final iconSel = t['iconSelected'];
      String? iconSelected;
      if (iconSel != null) {
        if (iconSel is! String || !kTabIcons.containsKey(iconSel)) {
          bad('选中图标「$iconSel」不在白名单里', field: '$path/iconSelected');
        } else {
          iconSelected = iconSel;
        }
      }
      tabs.add(UiTab(
        page: page,
        label: label,
        icon: icon,
        iconSelected: iconSelected,
      ));
    }
  }

  // page flags
  var page = const UiPage();
  final rawPage = decoded['page'];
  if (rawPage != null) {
    if (rawPage is! Map<String, dynamic>) {
      bad('page 必须是对象', field: '/page');
    } else {
      unknownKeys(rawPage, const {'showTopBar', 'showExamStrip'}, '/page');
      bool flag(String k, bool dflt) {
        final v = rawPage[k];
        if (v == null) return dflt;
        if (v is bool) return v;
        bad('「$k」必须是 true/false', field: '/page/$k');
        return dflt;
      }
      page = UiPage(
        showTopBar: flag('showTopBar', true),
        showExamStrip: flag('showExamStrip', true),
      );
    }
  }

  // output
  UiOutput? output;
  final rawOut = decoded['output'];
  if (rawOut != null) {
    if (rawOut is! Map<String, dynamic>) {
      bad('output 必须是对象', field: '/output');
    } else {
      unknownKeys(rawOut, const {'weekText'}, '/output');
      final wt = rawOut['weekText'];
      if (wt != null) {
        if (wt is! Map<String, dynamic>) {
          bad('weekText 必须是对象', field: '/output/weekText');
        } else {
          unknownKeys(wt, const {'lines', 'row', 'separator'}, '/output/weekText');
          final lines = <TextTemplate>[];
          final rawLines = wt['lines'];
          if (rawLines != null) {
            if (rawLines is! List) {
              bad('lines 必须是字符串数组', field: '/output/weekText/lines');
            } else {
              for (var i = 0; i < rawLines.length; i++) {
                final l = rawLines[i];
                if (l is! String) {
                  bad('lines[$i] 必须是字符串', field: '/output/weekText/lines/$i');
                  continue;
                }
                final c = compileTemplate(l, allowedKeys: kOutputKeys);
                if (!c.ok) {
                  bad('lines[$i] 写错了：${c.error}', field: '/output/weekText/lines/$i');
                } else {
                  lines.add(c.template!);
                }
              }
            }
          }
          final rowRaw = wt['row'];
          TextTemplate? row;
          if (rowRaw == null) {
            bad('缺少 row（每行怎么输出）', field: '/output/weekText/row');
          } else if (rowRaw is! String) {
            bad('row 必须是字符串', field: '/output/weekText/row');
          } else {
            final c = compileTemplate(rowRaw, allowedKeys: kOutputKeys);
            if (!c.ok) {
              bad('row 写错了：${c.error}', field: '/output/weekText/row');
            } else {
              row = c.template!;
            }
          }
          final sep = wt['separator'];
          var separator = '\n';
          if (sep != null) {
            if (sep is String) {
              separator = sep;
            } else {
              bad('separator 必须是字符串', field: '/output/weekText/separator');
            }
          }
          if (row != null) {
            output = UiOutput(lines: lines, row: row, separator: separator);
          }
        }
      }
    }
  }

  if (issues.isNotEmpty) return UiParseResult(null, issues);
  return UiParseResult(
    UiBundle(id: id, title: title, tabs: tabs, output: output, page: page),
    const [],
  );
}

/// 内置界面（解析失败是不可能的；真失败就抛，让启动期就暴露问题）
UiBundle builtinUi() {
  final r = parseUi(kDefaultUiJson);
  if (!r.ok) {
    throw StateError('内置 ui 插件不合法：${r.issues.map((i) => i.message).join('; ')}');
  }
  return r.value!;
}
