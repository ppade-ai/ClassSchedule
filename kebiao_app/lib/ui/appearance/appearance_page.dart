/// 外观（背景 mod）：装一个 JSON 就换背景/主题色/卡片样式
///
/// 与「导入规则」并列为第二类插件：
/// - 规则插件决定"外部表格怎么读进来"
/// - 外观插件决定"界面长什么样"，**只影响渲染，不碰课表数据**
///
/// 图片以 data URL 内联在 JSON 里（第一版先不做相册选图：那要新增 SAF + Kotlin 代码）。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../../core/appearance/appearance.dart';
import '../timetable/timetable_controller.dart';

class AppearancePage extends StatelessWidget {
  final TimetableController controller;

  const AppearancePage({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('外观（背景 mod）')),
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final a = controller.appearance;
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          _SeedDot(seed: a.resolvedSeed),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  a.title,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  a.id,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: Colors.grey.shade600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (!a.hasBackground && a.seed == null)
                            Text(
                              '默认',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Colors.grey.shade600,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (a.hasBackground)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.memory(
                            a.image!,
                            height: 120,
                            width: double.infinity,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            excludeFromSemantics: true,
                          ),
                        ),
                      const SizedBox(height: 8),
                      Text(
                        [
                          '主题色 ${a.seed == null ? '内置' : '自定义'}',
                          '深浅色 ${switch (a.mode) {
                            AppearanceMode.system => '跟随系统',
                            AppearanceMode.light => '浅色',
                            AppearanceMode.dark => '深色',
                          }}',
                          '背景 ${a.hasBackground ? '有' : '无'}',
                          '圆角 ${a.cardRadius.toStringAsFixed(0)}',
                          '卡片不透明度 ${(a.cardOpacity * 100).toStringAsFixed(0)}%',
                        ].join(' · '),
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: Colors.grey.shade700,
                        ),
                      ),
                      if (controller.appearanceIssues.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        for (final i in controller.appearanceIssues.take(5))
                          Text(
                            '· ${i.message}',
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => showAppearanceImportDialog(context, controller),
                icon: const Icon(Icons.add),
                label: const Text('粘贴 JSON 安装'),
              ),
              const SizedBox(height: 4),
              TextButton.icon(
                onPressed: () async {
                  const skeleton = '{\n'
                      '  "schema": 1,\n'
                      '  "id": "mod.my",\n'
                      '  "title": "我的外观",\n'
                      '  "theme": { "seed": "#0EA5E9", "mode": "system" },\n'
                      '  "card": { "radius": 10, "opacity": 0.95 }\n'
                      '}\n'
                      '\n'
                      '// 想加背景就把 background 加回来（image 用 data URL）：\n'
                      '// "background": { "image": "data:image/png;base64,....",\n'
                      '//                 "fit": "cover", "opacity": 0.8, "dim": 0.2 }\n';
                  await Clipboard.setData(const ClipboardData(text: skeleton));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('示例外观已复制（改完粘回「粘贴 JSON 安装」）')),
                  );
                },
                icon: const Icon(Icons.copy_all_outlined, size: 16),
                label: const Text('复制示例外观'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => _confirmReset(context),
                icon: const Icon(Icons.restart_alt),
                label: const Text('恢复默认外观'),
              ),
              const SizedBox(height: 16),
              Text(
                '怎么写：\n'
                '· 图片用 data URL 内联：data:image/png;base64,...（支持 png/jpeg/webp，'
                'gif 会动）\n'
                '· 只改界面，课表数据一个字节都不动；装错了点「恢复默认外观」即可\n'
                '· 单张图上限 ${kMaxAppearanceImageBytes ~/ (1024 * 1024)}MB，'
                '整个文件上限 ${kMaxAppearanceJsonBytes ~/ (1024 * 1024)}MB',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.6,
                  color: Colors.grey.shade700,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _confirmReset(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('恢复默认外观？'),
        content: const Text('会删掉当前外观 mod，界面回到内置蓝色主题、无背景。\n课表数据不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('恢复默认'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final done = await controller.resetAppearance();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(done ? '已恢复默认外观' : '恢复失败：${controller.storageError ?? '未知原因'}'),
      ),
    );
  }
}

class _SeedDot extends StatelessWidget {
  final int seed;
  const _SeedDot({required this.seed});

  @override
  Widget build(BuildContext context) => Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: Color(seed),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.black12),
        ),
      );
}

/// 粘贴 JSON → 当场校验 → 应用
Future<void> showAppearanceImportDialog(
  BuildContext context,
  TimetableController c,
) async {
  final text = TextEditingController();
  Appearance? parsed;
  List<dynamic> issues = const [];
  Timer? debounce;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        void validate() {
          final input = text.text.trim();
          if (input.isEmpty) {
            setState(() {
              parsed = null;
              issues = const [];
            });
            return;
          }
          final r = parseAppearance(input);
          setState(() {
            parsed = r.value;
            issues = r.issues;
          });
        }

        void scheduleValidate() {
          debounce?.cancel();
          debounce = Timer(const Duration(milliseconds: 300), validate);
        }

        return AlertDialog(
          title: const Text('粘贴外观 JSON'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '校验在**应用之前**：不合法一个字节都不会落盘，界面也不会变。',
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
                        onPressed: () async {
                          final data =
                              await Clipboard.getData(Clipboard.kTextPlain);
                          final s = data?.text ?? '';
                          if (s.isEmpty) return;
                          text.text = s;
                          setState(() {});
                        },
                      ),
                      const Spacer(),
                      if (text.text.trim().isNotEmpty)
                        Text(
                          parsed != null
                              ? '✓ ${parsed!.title}'
                              : '× ${issues.length} 处问题',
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
                      labelText: '外观 JSON',
                      hintText: '{ "schema": 1, "theme": {...}, "background": {...} }',
                      border: OutlineInputBorder(),
                      alignLabelWithHint: true,
                    ),
                    onChanged: (_) => scheduleValidate(),
                  ),
                  if (issues.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    for (final i in issues.take(8))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (i.field.isNotEmpty)
                              Text(
                                i.field,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                  color: Colors.grey,
                                ),
                              ),
                            Text(
                              i.message,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.35,
                                color: Theme.of(ctx).colorScheme.error,
                              ),
                            ),
                            if (i.hint.isNotEmpty)
                              Text(
                                '建议：${i.hint}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  height: 1.35,
                                  color: Colors.grey.shade700,
                                ),
                              ),
                          ],
                        ),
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
              onPressed: parsed == null
                  ? null
                  : () async {
                      final errs = await c.applyAppearance(text.text.trim());
                      if (!ctx.mounted) return;
                      if (errs.isNotEmpty) {
                        setState(() => issues = errs);
                        return;
                      }
                      final messenger = ScaffoldMessenger.of(context);
                      Navigator.pop(ctx);
                      messenger.showSnackBar(
                        SnackBar(content: Text('已应用：${parsed!.title}')),
                      );
                    },
              child: const Text('应用'),
            ),
          ],
        );
      },
    ),
  );
  debounce?.cancel();
  text.dispose();
}
