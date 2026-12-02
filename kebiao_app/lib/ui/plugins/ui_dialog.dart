/// 「界面（Tab/输出）」的安装弹窗
///
/// 只做一件事：把一份 `ui v1` JSON 装进去。校验在前、落盘在后。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard;

import '../../core/plugins/ui_bundle.dart';
import '../timetable/timetable_controller.dart';

const String kUiSkeleton = '''
{
  "schema": 1,
  "id": "ui.my",
  "title": "我的界面",
  "tabs": [
    { "page": "timetable", "label": "课表", "icon": "grid_view" },
    { "page": "me", "label": "我的", "icon": "person" }
  ],
  "page": { "showTopBar": true, "showExamStrip": true },
  "output": {
    "weekText": {
      "lines": ["第 {week} 周共 {count} 门课"],
      "row": "{index}. {name}（{room}）",
      "separator": "\\\\n"
    }
  }
}
''';

Future<void> showUiImportDialog(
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
          final r = parseUi(input);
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
          title: const Text('粘贴界面 JSON'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '能改：底部 Tab（文案/图标/顺序/数量）、顶栏与考试条是否显示、'
                    '"复制本周课程文本"的格式。页面本身仍由内核实现。',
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
                          final d = await Clipboard.getData(Clipboard.kTextPlain);
                          final s = d?.text ?? '';
                          if (s.isEmpty) return;
                          text.text = s;
                          validate();
                        },
                      ),
                      const SizedBox(width: 4),
                      TextButton.icon(
                        icon: const Icon(Icons.copy_all_outlined, size: 16),
                        label: const Text('示例'),
                        onPressed: () {
                          text.text = kUiSkeleton;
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
                    maxLines: 12,
                    minLines: 8,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                    decoration: const InputDecoration(
                      labelText: '界面 JSON',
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
              onPressed: () async {
                await c.resetUi();
                if (!ctx.mounted) return;
                Navigator.pop(ctx);
              },
              child: const Text('恢复默认'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: !valid
                  ? null
                  : () async {
                      final errs = await c.applyUi(text.text.trim());
                      if (!ctx.mounted) return;
                      if (errs.isNotEmpty) {
                        setState(() => issues = errs);
                        return;
                      }
                      final messenger = ScaffoldMessenger.of(context);
                      Navigator.pop(ctx);
                      messenger.showSnackBar(
                        const SnackBar(content: Text('已安装界面插件')),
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
