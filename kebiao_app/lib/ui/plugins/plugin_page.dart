/// 插件页：看已装的导入规则、粘贴 JSON 安装、删除
///
/// 为什么要有这一页：规则内核早就在了，但"装进去"只能靠改代码。
/// 这一页把「换一所学校 = 换一份 JSON」变成用户能自己完成的操作：
/// 粘贴 → 当场校验（列出 JSON 指针级别的错误）→ 保存到 `plugins/<id>.json`。
///
/// 生效顺序：插件按文件名排序在前，内置「通用表格」规则永远兜底。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, rootBundle;

import '../../core/rules/builtin_rules.dart' show kBuiltinRuleJson;
import '../../core/rules/import_converter.dart';
import '../../core/rules/installed_plugin.dart';
import '../../core/rules/rule_error.dart';
import '../../core/rules/rule_parse.dart';
import '../../core/rules/rule_spec.dart';
import '../timetable/timetable_controller.dart';

class PluginPage extends StatelessWidget {
  final TimetableController controller;

  const PluginPage({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('导入规则（插件）')),
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final plugins = controller.plugins;
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '换一所学校 = 换一份规则 JSON',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '规则只描述「哪一列对应哪个字段、值怎么变形」，'
                        '能不能进课表由内核校验。所以装一个规则不会弄坏已有数据，'
                        '装错了删掉即可。\n'
                        '生效顺序：插件（按文件名）→ 内置「通用表格」兜底。',
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.45,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.copy_all_outlined, size: 16),
                      label: const Text('复制内置规则'),
                      onPressed: () => _copyTemplate(
                        context,
                        '内置规则',
                        () async => kBuiltinRuleJson,
                      ),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.school_outlined, size: 16),
                      label: const Text('复制示例插件'),
                      onPressed: () => _copyTemplate(
                        context,
                        '示例插件（某校导出）',
                        () => rootBundle.loadString(
                          'assets/format/plugin_example.json',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Text(
                  '拿到 JSON 后改列名、加别名就能用；装之前 App 会先做一遍加载期校验。',
                  style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
                ),
              ),
              const _SectionTitle('内置规则（不可删除）'),
              ListTile(
                leading: const Icon(Icons.inventory_2_outlined),
                title: const Text('通用表格（基础课 / 调课）'),
                subtitle: const Text('kebiao.builtin · 2 条规则 · 永远兜底'),
                dense: true,
              ),
              const SizedBox(height: 8),
              const _SectionTitle('已安装'),
              if (plugins.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Text(
                    '还没有装任何插件。点下面的「粘贴 JSON 安装」把 AI 生成（或别人分享）的规则贴进来。',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: Colors.grey.shade700,
                    ),
                  ),
                ),
              for (final p in plugins) _pluginTile(context, p),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => showPluginImportDialog(context, controller),
                icon: const Icon(Icons.add),
                label: const Text('粘贴 JSON 安装'),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 把一份模板复制到剪贴板：用户拿去改列名就是自己的插件
  Future<void> _copyTemplate(
    BuildContext context,
    String label,
    Future<String> Function() load,
  ) async {
    try {
      final text = await load();
      await Clipboard.setData(ClipboardData(text: text));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$label 已复制到剪贴板（改完粘回「粘贴 JSON 安装」）')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('复制失败：$e')));
    }
  }

  Widget _pluginTile(BuildContext context, InstalledPlugin p) {
    return ListTile(
      leading: Icon(
        p.usable ? Icons.extension : Icons.error_outline,
        color: p.usable ? null : Theme.of(context).colorScheme.error,
      ),
      title: Text(p.title),
      subtitle: Text(
        p.detail,
        style: TextStyle(
          fontSize: 12,
          color: p.usable ? null : Theme.of(context).colorScheme.error,
        ),
      ),
      dense: true,
      onTap: () => _showDetail(context, p),
      trailing: IconButton(
        tooltip: '删除',
        icon: const Icon(Icons.delete_outline),
        onPressed: () => _confirmDelete(context, p),
      ),
    );
  }

  Future<void> _showDetail(BuildContext context, InstalledPlugin p) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(p.title),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('文件：${p.fileName}', style: const TextStyle(fontSize: 12)),
                const SizedBox(height: 8),
                if (p.usable) ...[
                  Text(
                    'id：${p.rules!.id}',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  const SizedBox(height: 8),
                  for (final r in p.rules!.rules)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        '· ${r.title.isEmpty ? r.id : r.title}'
                        '（${r.target.name}，${r.fields.length} 个字段）',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                ] else
                  for (final e in p.errors.take(10))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        e.path.isEmpty ? e.message : '${e.path}\n${e.message}',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, InstalledPlugin p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这个规则？'),
        content: Text('${p.title}\n\n只影响导入时用哪套规则，已经导入的课表不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await controller.removePlugin(p.fileName);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('删除失败：$e')));
      return;
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('已删除 ${p.title}')));
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Colors.grey.shade700,
          ),
        ),
      );
}

/// 粘贴 JSON → 当场校验 → 安装
Future<void> showPluginImportDialog(
  BuildContext context,
  TimetableController c,
) async {
  final text = TextEditingController();
  RuleSet? parsed;
  List<RuleError> errors = const [];
  Timer? debounce;
  var importing = false;

  Future<void> pasteFromClipboard(void Function(void Function()) setState) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final s = data?.text ?? '';
    if (s.isEmpty) return;
    text.text = s;
    setState(() {});
  }

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        void validate() {
          final input = text.text.trim();
          if (input.isEmpty) {
            setState(() {
              parsed = null;
              errors = const [];
            });
            return;
          }
          final r = RuleParser.parseSet(input);
          setState(() {
            parsed = r.value;
            errors = r.errors;
          });
        }

        void scheduleValidate() {
          debounce?.cancel();
          debounce = Timer(const Duration(milliseconds: 300), validate);
        }

        return AlertDialog(
          title: const Text('粘贴规则 JSON'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '把规则 JSON 整段贴进来。校验是**加载期**做的：'
                    '未知键、未知算子、字段名写错、漏必需字段、超出硬上限都会被指出来。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: Colors.grey.shade700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      TextButton.icon(
                        icon: const Icon(Icons.content_paste, size: 16),
                        label: const Text('从剪贴板粘贴'),
                        onPressed: () => pasteFromClipboard(setState),
                      ),
                      const Spacer(),
                      if (text.text.trim().isNotEmpty)
                        Text(
                          parsed != null
                              ? '✓ ${parsed!.title.isEmpty ? parsed!.id : parsed!.title}'
                                  '（${parsed!.rules.length} 条规则）'
                              : '× ${errors.length} 处问题',
                          style: TextStyle(
                            fontSize: 12,
                            color: parsed != null
                                ? Colors.green.shade700
                                : Theme.of(ctx).colorScheme.error,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: text,
                    maxLines: 10,
                    minLines: 6,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                    decoration: const InputDecoration(
                      labelText: '规则 JSON',
                      hintText: '{ "schema": 1, "id": "school.xxx", ... }',
                      border: OutlineInputBorder(),
                      alignLabelWithHint: true,
                    ),
                    onChanged: (_) => scheduleValidate(),
                  ),
                  if (errors.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      '共 ${errors.length} 处问题（改完再试）：',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(ctx).colorScheme.error,
                      ),
                    ),
                    const SizedBox(height: 4),
                    for (final e in errors.take(8))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (e.path.isNotEmpty)
                              Text(
                                e.path,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                  color: Colors.grey,
                                ),
                              ),
                            Text(
                              e.message,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.35,
                                color: Theme.of(ctx).colorScheme.error,
                              ),
                            ),
                            if (e.hint.isNotEmpty)
                              Text(
                                '建议：${e.hint}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  height: 1.35,
                                  color: Colors.grey.shade700,
                                ),
                              ),
                          ],
                        ),
                      ),
                    if (errors.length > 8)
                      Text(
                        '…还有 ${errors.length - 8} 处',
                        style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                      ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: (parsed == null || importing)
                  ? null
                  : () async {
                      setState(() => importing = true);
                      final errs = await c.importPlugin(text.text.trim());
                      if (!ctx.mounted) return;
                      if (errs.isNotEmpty) {
                        setState(() {
                          importing = false;
                          errors = errs;
                          parsed = null;
                        });
                        return;
                      }
                      final title = parsed!.title.isEmpty
                          ? parsed!.id
                          : parsed!.title;
                      final messenger = ScaffoldMessenger.of(context);
                      Navigator.pop(ctx);
                      messenger.showSnackBar(
                        SnackBar(content: Text('已安装：$title')),
                      );
                    },
              child: const Text('安装'),
            ),
          ],
        );
      },
    ),
  );
  debounce?.cancel();
  text.dispose();
}
