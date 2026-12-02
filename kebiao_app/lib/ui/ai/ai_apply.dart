/// 把 AI 识别出来的东西"落地"：**永远先预览，再由用户点写入**
///
/// 四条路：
/// - CSV（实验课/整表/调课）→ 走现有的导入管道：转换 → 逐行校验 → 预览弹窗 → 写入
/// - 导入规则 / 外观 / 交互 / 界面 → 再校验一次 → 确认弹窗 → 应用
library;

import 'package:flutter/material.dart';

import '../../core/ai/ai_reply.dart';
import '../../core/import/import_plan.dart';
import '../../core/parse/patch_parser.dart' show parsePatchLine;
import '../../core/parse/base_parser.dart' show parseBaseLine;
import '../../core/rules/import_converter.dart';
import '../../core/store/store_error.dart';
import '../import/import_preview.dart';
import '../timetable/timetable_controller.dart';

class AiApplyHost {
  final TimetableController controller;

  const AiApplyHost({required this.controller});

  /// 返回 true = 已处理（可以关掉 AI 页）；false = 用户取消/失败
  Future<bool> apply(BuildContext context, AiPayload payload) async {
    switch (payload.kind) {
      case AiPayloadKind.csv:
        return _applyCsv(context, payload);
      case AiPayloadKind.rules:
        return _applyPlugin(context, payload);
      case AiPayloadKind.appearance:
        return _applyAppearance(context, payload);
      case AiPayloadKind.interaction:
        return _applyInteraction(context, payload);
      case AiPayloadKind.ui:
        return _applyUi(context, payload);
      case AiPayloadKind.none:
        return false;
    }
  }

  Future<bool> _applyCsv(BuildContext context, AiPayload p) async {
    final r = ImportConverter.convertAll(p.text, controller.importRuleSets);
    if (!r.ok) {
      await _dialog(context, '转成标准行失败', r.issues.map((i) => i.message).join('\n'));
      return false;
    }
    final lines = r.standardText.split('\n');
    final isPatch = r.target == ImportTarget.patch;
    final bases = <dynamic>[];
    final patches = <dynamic>[];
    final bad = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.trim().isEmpty || line.trimLeft().startsWith('#')) continue;
      if (isPatch) {
        final x = parsePatchLine(line, lineNumber: i + 1);
        if (x.issues.isEmpty && x.value != null) {
          patches.add(x.value!);
        } else {
          bad.addAll(x.issues.map((e) => '第 ${i + 1} 行：${e.message}'));
        }
      } else {
        final x = parseBaseLine(line, lineNumber: i + 1);
        if (x.issues.isEmpty && x.value != null) {
          bases.add(x.value!);
        } else {
          bad.addAll(x.issues.map((e) => '第 ${i + 1} 行：${e.message}'));
        }
      }
    }
    if (bases.isEmpty && patches.isEmpty) {
      await _dialog(
        context,
        '没有可用的行',
        bad.isEmpty ? '转换结果为空' : bad.take(6).join('\n'),
      );
      return false;
    }
    if (bad.isNotEmpty) {
      final go = await _confirm(
        context,
        '有 ${bad.length} 行不合格',
        '${bad.take(5).join('\n')}\n\n忽略这些行，继续处理 ${bases.length + patches.length} 行？',
      );
      if (go != true) return false;
    }
    if (!context.mounted) return false;

    // 与「批量文本」完全同一条写入路径：预览 → 用户点「写入」
    if (isPatch) {
      final incoming = patches.cast<dynamic>();
      final plan = planPatches(incoming.cast(), controller.patches);
      final d = await showPatchImportPreview(
        context,
        incoming: incoming.cast(),
        existing: controller.patches,
        overwrite: false,
      );
      if (d == null) return false;
      final toWrite = plan.selection(includeConflicts: d.includeConflicts);
      if (toWrite.isEmpty) return false;
      await controller.appendPatches(toWrite.cast());
    } else {
      final incoming = bases.cast<dynamic>();
      final plan = planBaseCourses(incoming.cast(), controller.baseCourses);
      final d = await showCourseImportPreview(
        context,
        incoming: incoming.cast(),
        existing: controller.baseCourses,
        overwrite: false,
      );
      if (d == null) return false;
      final toWrite = plan.selection(includeConflicts: d.includeConflicts);
      if (toWrite.isEmpty) return false;
      await controller.appendBaseCourses(toWrite.cast());
    }
    return true;
  }

  Future<bool> _applyPlugin(BuildContext context, AiPayload p) async {
    final errs = await controller.importPlugin(p.text);
    if (errs.isEmpty) return true;
    if (!context.mounted) return false;
    await _dialog(context, '规则没通过校验', errs.take(6).map((e) => e.message).join('\n'));
    return false;
  }

  Future<bool> _applyAppearance(BuildContext context, AiPayload p) async {
    final ok = await _confirm(
      context,
      '装成外观 mod？',
      '只会改界面（背景/主题/卡片/网格），不碰课表数据。随时可以恢复默认。',
    );
    if (ok != true) return false;
    try {
      final errs = await controller.applyAppearance(p.text);
      if (errs.isEmpty) return true;
      if (!context.mounted) return false;
      await _dialog(context, '外观没通过校验', errs.take(6).map((e) => e.message).join('\n'));
      return false;
    } on StoreException catch (e) {
      if (!context.mounted) return false;
      await _dialog(context, '保存失败', e.message);
      return false;
    }
  }

  Future<bool> _applyInteraction(BuildContext context, AiPayload p) async {
    final ok = await _confirm(
      context,
      '装成交互插件？',
      '会替换当前的「更多」菜单与点卡片行为；只调用内核白名单动作，不跑代码。',
    );
    if (ok != true) return false;
    final errs = await controller.applyInteractions(p.text);
    if (errs.isEmpty) return true;
    if (!context.mounted) return false;
    await _dialog(context, '交互没通过校验', errs.take(6).map((e) => e.message).join('\n'));
    return false;
  }

  Future<bool> _applyUi(BuildContext context, AiPayload p) async {
    final ok = await _confirm(
      context,
      '装成界面插件？',
      '会改底部 Tab / 顶栏显隐 / 复制格式。随时可以在「我的 → 界面」里恢复默认。',
    );
    if (ok != true) return false;
    final errs = await controller.applyUi(p.text);
    if (errs.isEmpty) return true;
    if (!context.mounted) return false;
    await _dialog(context, '界面没通过校验', errs.take(6).map((e) => e.message).join('\n'));
    return false;
  }

  Future<bool?> _confirm(BuildContext context, String title, String body) =>
      showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('继续'),
            ),
          ],
        ),
      );

  Future<void> _dialog(BuildContext context, String title, String body) =>
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(body)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
}
