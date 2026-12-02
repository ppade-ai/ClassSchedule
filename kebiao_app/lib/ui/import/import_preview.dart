/// 导入预览：先看清「新增 / 重复 / 冲突」，再决定写不写
///
/// 这是阶段 3 的核心：把"解析完直接写"改成"看一眼再写"。
/// 去重保证同一份文件粘两次不会翻倍，冲突提示保证"两门课撞在同一格"不会被静默吞掉。
library;

import 'package:flutter/material.dart';

import '../../core/import/import_plan.dart';
import '../../core/model/base_course.dart';
import '../../core/model/enums.dart';
import '../../core/model/patch.dart';

/// 用户在预览里做出的决定
class ImportDecision {
  /// 是否把「与现有课程同格冲突」的也一起写入
  final bool includeConflicts;

  const ImportDecision({required this.includeConflicts});
}

/// 课程导入预览（返回 null = 用户取消）
Future<ImportDecision?> showCourseImportPreview(
  BuildContext context, {
  required List<BaseCourse> incoming,
  required List<BaseCourse> existing,
  required bool overwrite,
}) {
  final plan = planBaseCourses(incoming, existing);
  final rows = <_Row>[
    for (final c in plan.fresh) _Row(_courseText(c), _Kind.fresh),
    for (final c in plan.duplicates) _Row(_courseText(c), _Kind.duplicate),
    for (final c in plan.conflicts) _Row(_courseText(c), _Kind.conflict),
  ];
  return _show(
    context,
    unit: '基础课',
    overwrite: overwrite,
    existingCount: existing.length,
    fresh: plan.fresh.length,
    duplicates: plan.duplicates.length,
    conflicts: plan.conflicts.length,
    rows: rows,
  );
}

/// 补丁导入预览（补丁不存在"冲突"概念，只去重）
Future<ImportDecision?> showPatchImportPreview(
  BuildContext context, {
  required List<Patch> incoming,
  required List<Patch> existing,
  required bool overwrite,
}) {
  final plan = planPatches(incoming, existing);
  final rows = <_Row>[
    for (final p in plan.fresh) _Row(_patchText(p), _Kind.fresh),
    for (final p in plan.duplicates) _Row(_patchText(p), _Kind.duplicate),
  ];
  return _show(
    context,
    unit: '补丁',
    overwrite: overwrite,
    existingCount: existing.length,
    fresh: plan.fresh.length,
    duplicates: plan.duplicates.length,
    conflicts: 0,
    rows: rows,
  );
}

String _courseText(BaseCourse c) {
  final wt = c.weekType.code.isEmpty ? '' : ' · ${c.weekType.code}周';
  return '${c.name} · 周${c.weekday} 第${c.startPeriod}-${c.endPeriod}节'
      ' · ${c.startWeek}-${c.endWeek}周$wt';
}

String _patchText(Patch p) {
  final loc = p.locationType.code == 'exactDate'
      ? p.locationValue
      : '第${p.locationValue}周';
  return '${p.action.label} · $loc · 周${p.weekday} 第${p.startPeriod}-${p.endPeriod}节'
      '${p.name.isEmpty ? '' : ' · ${p.name}'}';
}

enum _Kind { fresh, duplicate, conflict }

class _Row {
  final String text;
  final _Kind kind;
  const _Row(this.text, this.kind);
}

String _kindLabel(_Kind k) => switch (k) {
      _Kind.fresh => '新增',
      _Kind.duplicate => '重复',
      _Kind.conflict => '冲突',
    };

Color _kindColor(_Kind k, ColorScheme cs) => switch (k) {
      _Kind.fresh => Colors.green.shade700,
      _Kind.duplicate => Colors.grey.shade600,
      _Kind.conflict => Colors.orange.shade800,
    };

Future<ImportDecision?> _show(
  BuildContext context, {
  required String unit,
  required bool overwrite,
  required int existingCount,
  required int fresh,
  required int duplicates,
  required int conflicts,
  required List<_Row> rows,
}) {
  return showDialog<ImportDecision>(
    context: context,
    builder: (ctx) => _PreviewDialog(
      unit: unit,
      overwrite: overwrite,
      existingCount: existingCount,
      fresh: fresh,
      duplicates: duplicates,
      conflicts: conflicts,
      rows: rows,
    ),
  );
}

class _PreviewDialog extends StatefulWidget {
  final String unit;
  final bool overwrite;
  final int existingCount;
  final int fresh;
  final int duplicates;
  final int conflicts;
  final List<_Row> rows;

  const _PreviewDialog({
    required this.unit,
    required this.overwrite,
    required this.existingCount,
    required this.fresh,
    required this.duplicates,
    required this.conflicts,
    required this.rows,
  });

  @override
  State<_PreviewDialog> createState() => _PreviewDialogState();
}

class _PreviewDialogState extends State<_PreviewDialog> {
  bool _includeConflicts = true;

  int get _writeCount => widget.fresh + (_includeConflicts ? widget.conflicts : 0);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text('导入${widget.unit}：预览'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.overwrite
                    ? '将用这 ${widget.rows.length} 行替换现有的 '
                        '${widget.existingCount} 条${widget.unit}，原有数据会被删除'
                        '（保存前自动备份，保留最近 5 份）。'
                    : '新增 ${widget.fresh} 条'
                        '${widget.duplicates > 0 ? ' · 重复 ${widget.duplicates} 条（跳过）' : ''}'
                        '${widget.conflicts > 0 ? ' · 冲突 ${widget.conflicts} 条' : ''}',
                style: const TextStyle(fontSize: 13, height: 1.45),
              ),
              if (widget.conflicts > 0) ...[
                const SizedBox(height: 4),
                CheckboxListTile(
                  value: _includeConflicts,
                  onChanged: (v) => setState(() => _includeConflicts = v ?? true),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    '同时写入冲突的 ${widget.conflicts} 条（与现有课程同格）',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ],
              const Divider(height: 16),
              if (widget.rows.isEmpty)
                Text(
                  '没有可写入的内容。',
                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700),
                )
              else
                for (final r in widget.rows.take(20))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          margin: const EdgeInsets.only(top: 1, right: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(color: _kindColor(r.kind, cs)),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            _kindLabel(r.kind),
                            style: TextStyle(
                              fontSize: 10.5,
                              color: _kindColor(r.kind, cs),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            r.text,
                            style: const TextStyle(fontSize: 12.5, height: 1.35),
                          ),
                        ),
                      ],
                    ),
                  ),
              if (widget.rows.length > 20)
                Text(
                  '…还有 ${widget.rows.length - 20} 条',
                  style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                ),
              if (_writeCount == 0) ...[
                const SizedBox(height: 8),
                Text(
                  '这些内容都已经在课表里了，不需要重复写入。',
                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _writeCount == 0
              ? null
              : () => Navigator.pop(
                    context,
                    ImportDecision(includeConflicts: _includeConflicts),
                  ),
          child: Text(
            widget.overwrite
                ? '覆盖写入 $_writeCount 条'
                : '写入 $_writeCount 条',
          ),
        ),
      ],
    );
  }
}
