/// 交互（动作 mod）：用 JSON 改"点卡片干什么""菜单里多几项"
///
/// 执行边界：插件只能点名**内核白名单动作**，不能跑代码。
/// 条件与文案用封闭表达式/模板，写错在安装时就报错。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../../core/plugins/interaction.dart';
import '../timetable/timetable_controller.dart';

class InteractionPage extends StatelessWidget {
  final TimetableController controller;

  const InteractionPage({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('交互（动作 mod）')),
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final s = controller.interaction;
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.isEmpty ? '默认交互' : s.title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        s.isEmpty ? '（没有装动作 mod）' : s.id,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Colors.grey.shade600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        [
                          '点卡片：${s.cardTap == null ? '打开详情（默认）' : s.cardTap!.verb}',
                          '菜单附加项：${s.moreMenu.length} 个',
                        ].join('\n'),
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: Colors.grey.shade700,
                        ),
                      ),
                      if (controller.interactionIssues.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        for (final i in controller.interactionIssues.take(5))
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
                onPressed: () => showInteractionImportDialog(context, controller),
                icon: const Icon(Icons.add),
                label: const Text('粘贴 JSON 安装'),
              ),
              const SizedBox(height: 4),
              TextButton.icon(
                onPressed: () async {
                  const skeleton = '{\n'
                      '  "schema": 1,\n'
                      '  "id": "mod.my",\n'
                      '  "title": "我的交互",\n'
                      '  "hooks": {\n'
                      '    "card.tap": { "action": "toast", "text": "点了 {course.name}" },\n'
                      '    "moreMenu": [\n'
                      '      { "action": "toast", "label": "本周 {count} 节",\n'
                      '        "text": "本周共 {count} 节课", "when": "count > 0" }\n'
                      '    ]\n'
                      '  }\n'
                      '}\n';
                  await Clipboard.setData(const ClipboardData(text: skeleton));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('示例已复制（改完粘回「粘贴 JSON 安装」）')),
                  );
                },
                icon: const Icon(Icons.copy_all_outlined, size: 16),
                label: const Text('复制示例'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  final done = await controller.resetInteractions();
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(done ? '已恢复默认交互' : '恢复失败')),
                  );
                },
                icon: const Icon(Icons.restart_alt),
                label: const Text('恢复默认交互'),
              ),
              const SizedBox(height: 16),
              Text(
                '能用的动作：${kInteractionActions.join(' / ')}\n'
                '能用的钩子：${kInteractionHooks.join(' / ')}\n'
                '条件可用字段：${kInteractionContextKeys.join(' / ')}\n\n'
                '插件只能点名上面这些动作，**不能执行代码**；'
                '写错（拼错字段、白名单外的动作）会在安装时直接拒绝，不会落盘。',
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
}

/// 粘贴 → 当场校验 → 应用
Future<void> showInteractionImportDialog(
  BuildContext context,
  TimetableController c,
) async {
  final text = TextEditingController();
  List<dynamic> issues = const [];
  var valid = false;
  Timer? debounce;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        void validate() {
          final input = text.text.trim();
          if (input.isEmpty) {
            setState(() {
              valid = false;
              issues = const [];
            });
            return;
          }
          final r = parseInteractions(input);
          setState(() {
            valid = r.ok;
            issues = r.issues;
          });
        }

        void schedule() {
          debounce?.cancel();
          debounce = Timer(const Duration(milliseconds: 300), validate);
        }

        return AlertDialog(
          title: const Text('粘贴交互 JSON'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      TextButton.icon(
                        icon: const Icon(Icons.content_paste, size: 16),
                        label: const Text('从剪贴板粘贴'),
                        onPressed: () async {
                          final d = await Clipboard.getData(Clipboard.kTextPlain);
                          final s = d?.text ?? '';
                          if (s.isEmpty) return;
                          text.text = s;
                          validate();
                        },
                      ),
                      const Spacer(),
                      if (text.text.trim().isNotEmpty)
                        Text(
                          valid ? '✓ 可以安装' : '× ${issues.length} 处问题',
                          style: TextStyle(
                            fontSize: 12,
                            color: valid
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
                      labelText: '交互 JSON',
                      border: OutlineInputBorder(),
                      alignLabelWithHint: true,
                    ),
                    onChanged: (_) => schedule(),
                  ),
                  if (issues.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    for (final i in issues.take(8))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          '${i.field.isEmpty ? '' : '${i.field}：'}${i.message}',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: Theme.of(ctx).colorScheme.error,
                          ),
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
              onPressed: !valid
                  ? null
                  : () async {
                      final errs = await c.applyInteractions(text.text.trim());
                      if (!ctx.mounted) return;
                      if (errs.isNotEmpty) {
                        setState(() => issues = errs);
                        return;
                      }
                      final messenger = ScaffoldMessenger.of(context);
                      Navigator.pop(ctx);
                      messenger.showSnackBar(
                        const SnackBar(content: Text('已安装交互插件')),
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
