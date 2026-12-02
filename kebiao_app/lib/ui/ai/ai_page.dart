/// AI 助手（离线版）：选场景 → 复制提示词 → 把 AI 的回包粘回来 → 预览 → 你决定是否入库
///
/// 为什么不做"App 内直连 API"：那需要 `INTERNET` 权限，而本 App 的承是**不联网**。
/// 这个页面把"去找豆包/DeepSeek 来回折腾"的摩擦降到最小，同时保持零权限：
/// 提示词现成、回包自动识别、导入前一定先给预览。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../../core/ai/ai_prompt.dart';
import '../../core/ai/ai_reply.dart';
import 'ai_apply.dart';

class AiPage extends StatefulWidget {
  final AiApplyHost host;

  const AiPage({super.key, required this.host});

  @override
  State<AiPage> createState() => _AiPageState();
}

class _AiPageState extends State<AiPage> {
  AiScene _scene = AiScene.labCourse;
  final _extra = TextEditingController();
  final _reply = TextEditingController();
  AiPayload? _payload;
  String? _problem;

  @override
  void dispose() {
    _extra.dispose();
    _reply.dispose();
    super.dispose();
  }

  Future<void> _copyPrompt() async {
    final prompt = buildAiPrompt(
      _scene,
      extra: _extra.text.isEmpty ? null : _extra.text,
    );
    await Clipboard.setData(ClipboardData(text: prompt));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('提示词已复制：发给任意 AI，再把它的回复粘回下面')),
    );
  }

  void _parseReply() {
    final p = parseAiReply(_reply.text);
    setState(() {
      _payload = p;
      _problem = p.isNone ? p.issues.map((i) => i.message).join('；') : null;
    });
  }

  Future<void> _copyRetry() async {
    final text = buildRetryPrompt(_scene, _problem ?? '格式不对');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('追问提示已复制：贴给 AI 让它重出一次')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = _payload;
    return Scaffold(
      appBar: AppBar(title: const Text('AI 助手')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('1. 选择要做什么',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  SegmentedButton<AiScene>(
                    segments: [
                      for (final s in AiScene.values)
                        ButtonSegment(value: s, label: Text(s.label)),
                    ],
                    selected: {_scene},
                    onSelectionChanged: (v) => setState(() {
                      _scene = v.first;
                      _payload = null;
                      _problem = null;
                    }),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _extra,
                    maxLines: 3,
                    minLines: 2,
                    decoration: const InputDecoration(
                      labelText: '补充要求（可空）',
                      hintText: '例：实验课都在周三下午；第 3-4 节；只整理「其他课程」那一段',
                      border: OutlineInputBorder(),
                      alignLabelWithHint: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      FilledButton.icon(
                        onPressed: _copyPrompt,
                        icon: const Icon(Icons.copy_all_outlined, size: 18),
                        label: const Text('复制提示词'),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '复制后发给豆包 / DeepSeek / 任意 AI，连同课表截图或文字一起发',
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.4,
                            color: Colors.grey.shade700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('2. 把 AI 的回复粘回来',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _reply,
                    maxLines: 8,
                    minLines: 5,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                    decoration: const InputDecoration(
                      labelText: 'AI 回复原文（可以有解释文字，我会自己找）',
                      border: OutlineInputBorder(),
                      alignLabelWithHint: true,
                    ),
                    onChanged: (_) {
                      if (_payload != null || _problem != null) {
                        setState(() {
                          _payload = null;
                          _problem = null;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          final d = await Clipboard.getData(Clipboard.kTextPlain);
                          final s = d?.text ?? '';
                          if (s.isEmpty) return;
                          _reply.text = s;
                          _parseReply();
                        },
                        icon: const Icon(Icons.content_paste, size: 16),
                        label: const Text('从剪贴板粘贴'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _reply.text.trim().isEmpty ? null : _parseReply,
                        child: const Text('识别'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (p != null) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.isNone ? '✗ ${p.title}' : '✓ ${p.title}',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: p.isNone
                            ? Theme.of(context).colorScheme.error
                            : Colors.green.shade700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      describePayload(p),
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                    ),
                    if (p.issues.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      for (final i in p.issues.take(5))
                        Text(
                          '· ${i.message}',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _copyRetry,
                        icon: const Icon(Icons.replay, size: 16),
                        label: const Text('复制追问提示'),
                      ),
                    ],
                    if (!p.isNone) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          FilledButton.icon(
                            onPressed: () async {
                              final ok = await widget.host.apply(context, p);
                              if (!context.mounted) return;
                              if (ok) Navigator.pop(context);
                            },
                            icon: const Icon(Icons.playlist_add_check),
                            label: const Text('先看看再决定'),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: () => setState(() {
                              _payload = null;
                              _reply.clear();
                            }),
                            child: const Text('丢弃'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '不会直接写进课表：会先弹出预览，确认后由你点「写入」。',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            '为什么是复制粘贴而不是 App 内直连：本 App 不带网络权限，'
            '课表数据不会离开这台设备。这个助手只做"提示词 + 回包识别 + 预览"，'
            'AI 那一步由你选的外部 App 完成。',
            style: TextStyle(
              fontSize: 11.5,
              height: 1.6,
              color: Colors.grey.shade600,
            ),
          ),
        ],
      ),
    );
  }
}
