/// 文件存储实现：`schools/<学校ID>/` 真实文件读写（M2）
/// 纯文本哲学：base_course.txt / course_patch.txt / time_config.ini / backup/
/// 零插件：路径来自 AppPaths（MethodChannel），文件 IO 用 dart:io
///
/// v0.18.1 起的三条硬约束：
/// 1. **原子写**：任何写都走 stage→verify→rename→verify，主文件永不停留在半截状态
/// 2. **写队列**：同一 store 的写操作串行，两次快速保存不会互相覆盖
/// 3. **只读锁**：读不懂的文件（未来版本/编码坏/读失败）禁止写入，避免降级覆盖
library;

import 'dart:convert';
import 'dart:io';

import '../format/format_version.dart';
import '../model/base_course.dart';
import '../model/exam_note.dart';
import '../model/patch.dart';
import '../parse/base_parser.dart';
import '../parse/exam_parser.dart';
import '../parse/line_audit.dart';
import '../parse/patch_parser.dart';
import '../parse/serialization_guard.dart';
import '../validate/issues.dart' show IssueSeverity;
import '../validate/validator.dart' show checkInputLimits;
import 'app_paths.dart';
import 'atomic_file.dart';
import 'backup_entry.dart';
import 'load_result.dart';
import 'safe_path.dart';
import 'school_store.dart';
import 'store_error.dart';

class FileSchoolStore implements SchoolStore {
  @override
  final String schoolId;

  /// 数据根目录（`init()` 里赋值；恢复流程会重新 init，所以不能是 final）
  late String rootPath;

  final WriteQueue _queue = WriteQueue();

  /// 同名归档判重用的自增序号（同一毫秒内多次归档也不会撞名）
  int _archiveSeq = 0;

  bool _readOnly = false;
  String? _readOnlyReason;

  FileSchoolStore(this.schoolId);

  @override
  bool get isReadOnly => _readOnly;

  @override
  String? get readOnlyReason => _readOnlyReason;

  @override
  void lockReadOnly(String reason) {
    _readOnly = true;
    _readOnlyReason = reason;
  }

  /// 通过了一次完整读取后解除保护（测试与"重新加载"用）
  void unlock() {
    _readOnly = false;
    _readOnlyReason = null;
  }

  /// 初始化目录结构（`schools/<id>/` 及其子目录）
  ///
  /// [safeSegment]：学校 ID 将来会来自插件规则，不能直接当路径用。
  Future<void> init() async {
    rootPath = '${await AppPaths.filesDir()}/schools/${safeSegment(schoolId)}';
    try {
      for (final d in ['', 'backup', 'archive', 'corrupt', 'plugins']) {
        await Directory(d.isEmpty ? rootPath : '$rootPath/$d')
            .create(recursive: true);
      }
      // 清理上次崩溃残留的 *.tmp（它们没有 rename 成功，内容不可信）
      await sweepTempFiles(Directory(rootPath));
    } on FileSystemException catch (e) {
      // 目录建不出来（磁盘满/沙箱不可写）也是 StoreException：
      // 上层只需要认一种异常，界面就能给出「原因」而不是永远转圈
      throw StoreException(
        '无法准备数据目录：${e.osError?.message ?? e.message}',
        cause: e,
      );
    }
  }

  File get baseFile => File('$rootPath/base_course.txt');
  File get patchFile => File('$rootPath/course_patch.txt');
  File get examFile => File('$rootPath/exam_note.txt');
  File get timeConfigFile => File('$rootPath/time_config.ini');

  // ---------------- 读 ----------------

  /// 读文件；不存在返回 null
  ///
  /// 读失败（权限/编码）**一律锁只读**：读不懂的文件，写它就是把数据改坏。
  Future<String?> _readText(File f) async {
    if (!await f.exists()) return null;
    try {
      return await f.readAsString();
    } on FileSystemException catch (e) {
      lockReadOnly('无法读取 ${_name(f)}：${e.osError?.message ?? e.message}');
      throw StoreException('读取失败：${e.osError?.message ?? e.message}', cause: e);
    } on FormatException catch (e) {
      // 非 UTF-8 字节
      lockReadOnly('${_name(f)} 编码损坏（文件不是 UTF-8 文本）');
      throw StoreException('${_name(f)} 编码损坏，已进入保护模式（不会覆盖该文件）', cause: e);
    }
  }

  /// 读文件前的版本闸门：未来版本 → 锁只读 + 抛 [UnsupportedFormatVersion]
  ///
  /// **不静默按 v1 解析**（那会把新字段当垃圾读掉，等于改坏用户的文件）
  void _ensureReadable(String text, File f) {
    final h = parseFormatHeader(text);
    if (!h.isSupported) {
      lockReadOnly('${_name(f)} 格式为 v${h.version}，本 App 只支持到 v$kFormatVersion');
      throw UnsupportedFormatVersion(found: h.version);
    }
  }

  /// 大小闸门：超过 5MB / 2 万行 → 拒绝加载（防止卡死或内存爆掉）
  ///
  /// 这两条上限以前写在 validator.dart 里但**没人调用**，等于纸面防护。
  void _ensureSize(String text, File f) {
    final issues = checkInputLimits(text, source: _name(f));
    if (issues == null) return;
    final fatal = issues
        .where((i) => i.severity == IssueSeverity.error)
        .toList();
    if (fatal.isEmpty) return;
    lockReadOnly('${_name(f)} 超出可处理的大小');
    throw StoreException('${_name(f)} 太大，已拒绝加载：${fatal.first.message}');
  }

  @override
  Future<LoadResult<List<BaseCourse>>> loadBaseCourses() async {
    final text = await _readText(baseFile);
    if (text == null) return const LoadResult(<BaseCourse>[]);
    _ensureSize(text, baseFile);
    _ensureReadable(text, baseFile);

    final r = parseBaseLines(text);
    final audit = auditBaseLines(text);
    final quarantined = audit.isEmpty
        ? null
        : await _quarantine(audit.rawLines, 'base_course.txt');
    return LoadResult(
      r.value ?? const <BaseCourse>[],
      issues: audit.issues,
      quarantinedPath: quarantined,
    );
  }

  @override
  Future<LoadResult<List<Patch>>> loadPatches() async {
    final text = await _readText(patchFile);
    if (text == null) return const LoadResult(<Patch>[]);
    _ensureSize(text, patchFile);
    _ensureReadable(text, patchFile);

    final r = parsePatchLines(text);
    final audit = auditPatchLines(text);
    final quarantined = audit.isEmpty
        ? null
        : await _quarantine(audit.rawLines, 'course_patch.txt');
    return LoadResult(
      r.value ?? const <Patch>[],
      issues: audit.issues,
      quarantinedPath: quarantined,
    );
  }

  @override
  Future<String> loadTimeConfig() async {
    final text = await _readText(timeConfigFile) ?? '';
    if (text.isEmpty) return '';
    // 作息/学期也是用户数据：同样要过大小与版本闸门（四份文件不能有一个是裸的）
    _ensureSize(text, timeConfigFile);
    _ensureReadable(text, timeConfigFile);
    return text;
  }

  @override
  Future<LoadResult<List<ExamNote>>> loadExams() async {
    final text = await _readText(examFile);
    if (text == null) return const LoadResult(<ExamNote>[]);
    _ensureSize(text, examFile);
    _ensureReadable(text, examFile);

    final r = parseExamLines(text);
    final audit = auditExamLines(text);
    final quarantined =
        audit.isEmpty ? null : await _quarantine(audit.rawLines, 'exam_note.txt');
    return LoadResult(
      r.value ?? const <ExamNote>[],
      issues: audit.issues,
      quarantinedPath: quarantined,
    );
  }

  // ---------------- 写 ----------------

  /// 所有写操作的统一入口：排队 + 检查只读锁
  Future<T> _writable<T>(Future<T> Function() action) {
    return _queue.run(() async {
      if (_readOnly) {
        throw StoreReadOnlyException(_readOnlyReason ?? '数据处于保护状态，已禁止写入');
      }
      return action();
    });
  }

  @override
  Future<void> saveBaseCourses(List<BaseCourse> courses) {
    return _writable(() async {
      await _guardNoFutureVersion(baseFile);
      // 序列化守卫：含 | / 换行的字段会被拒绝，不会写出读不回来的行
      final body = courses.map(safeBaseLine).join('\n');
      await atomicWriteString(baseFile, withFormatHeader(body));
    });
  }

  @override
  Future<void> savePatches(List<Patch> patches) {
    return _writable(() async {
      await _guardNoFutureVersion(patchFile);
      final body = patches.map(safePatchLine).join('\n');
      await atomicWriteString(patchFile, withFormatHeader(body));
    });
  }

  @override
  Future<void> saveExams(List<ExamNote> exams) {
    return _writable(() async {
      await _guardNoFutureVersion(examFile);
      final body = exams.map(safeExamLine).join('\n');
      await atomicWriteString(examFile, withFormatHeader(body));
    });
  }

  /// 两个文件一起写：先各自 stage（此时主文件都没动），再连续 commit；
  /// 第二个 commit 失败 → 用旧内容回滚第一个，避免"课表改了、补丁没改"的半套状态。
  @override
  Future<void> saveAll({List<BaseCourse>? base, List<Patch>? patches}) {
    return _writable(() async {
      if (base != null) await _guardNoFutureVersion(baseFile);
      if (patches != null) await _guardNoFutureVersion(patchFile);
      final baseText = base == null
          ? null
          : withFormatHeader(base.map(safeBaseLine).join('\n'));
      final patchText = patches == null
          ? null
          : withFormatHeader(patches.map(safePatchLine).join('\n'));

      // 回滚点：base 也要"读不出来就中止"，否则一旦 patch 的 commit 失败，
      // 我们会因为拿不到旧内容而跳过回滚 —— 正好留下注释要防的半套状态。
      final oldBase = baseText == null ? null : await _readForRollback(baseFile);
      final oldPatch = patchText == null ? null : await _readForRollback(patchFile);

      if (baseText != null) await stageString(baseFile, baseText);
      if (patchText != null) await stageString(patchFile, patchText);

      final committed = <File>[];
      try {
        if (baseText != null) {
          await commitStaged(baseFile);
          committed.add(baseFile);
        }
        if (patchText != null) {
          await commitStaged(patchFile);
          committed.add(patchFile);
        }
      } catch (e) {
        // 回滚：把已经 commit 的文件恢复成改之前的样子
        // 注意按 **path** 判断是哪个文件：`baseFile` 是 getter，每次都是新实例，
        // 用 identical() 比较会永远为 false（上一版就因此把 base 当成"原本不存在"删掉）
        for (final f in committed) {
          final old = f.path == baseFile.path ? oldBase : oldPatch;
          try {
            if (old == null) {
              if (await f.exists()) await f.delete();
            } else {
              await atomicWriteString(f, old);
            }
          } on StoreException {
            // 回滚也失败：只能把错误往上抛，至少让用户知道
          }
        }
        rethrow;
      }

      // 终检：两份都读回来比对
      if (baseText != null) await _verify(baseFile, baseText);
      if (patchText != null) await _verify(patchFile, patchText);
    });
  }

  @override
  Future<void> saveTimeConfig(String content) {
    return _writable(() async {
      await _guardNoFutureVersion(timeConfigFile);
      // 与另外三份文件一致：写入时补版本行，读取时才有得校验
      await atomicWriteString(timeConfigFile, withFormatHeader(content));
    });
  }

  // ---------------- 备份 / 归档 / 隔离 ----------------

  /// 编辑/导入前自动备份（每类文件保留最近 5 份，前缀区分类型）
  ///
  /// 备份**不受只读锁限制**：文件读不懂时更需要先把现场留一份。
  /// 用「字节拷贝 → 改名」而不是直接 `copy` 到目标名：断在半路只会留下 `.tmp`，
  /// 绝不会让备份列表里出现一份看起来完整、其实只有一半的"救命文件"。
  @override
  Future<void> backup({required String kind}) {
    return _queue.run(() async {
      final backupDir = Directory('$rootPath/backup');
      if (!await backupDir.exists()) await backupDir.create(recursive: true);
      final ts = DateTime.now().millisecondsSinceEpoch;
      final seg = safeSegment(kind, fallback: 'manual');
      for (final (name, file) in [
        ('base_course.txt', baseFile),
        ('course_patch.txt', patchFile),
        ('exam_note.txt', examFile),
        ('time_config.ini', timeConfigFile),
      ]) {
        if (!await file.exists()) continue;
        final dest = File('$rootPath/backup/${seg}_${ts}_$name');
        try {
          await copyOver(file, dest);
        } on FileSystemException {
          // 单份备份失败不阻断保存（但不会留下半截文件）
          await deleteQuietly(tempFileFor(dest));
        }
      }
      await _pruneBackups(backupDir, keep: 5);
    });
  }

  /// 按 (kind + 原文件名) 分组，各自保留最近 [keep] 份
  Future<void> _pruneBackups(Directory backupDir, {required int keep}) async {
    final entries = await backupDir.list().toList();
    final groups = <String, List<File>>{};
    for (final e in entries) {
      if (e is! File) continue;
      final name = e.uri.pathSegments.last;
      final m = RegExp(r'^(\w+)_\d+_(.+)$').firstMatch(name);
      if (m == null) continue;
      groups.putIfAbsent('${m.group(1)}_${m.group(2)}', () => []).add(e);
    }
    for (final list in groups.values) {
      list.sort((a, b) => a.path.compareTo(b.path));
      while (list.length > keep) {
        try {
          await list.removeAt(0).delete();
        } on FileSystemException {
          list.clear();
        }
      }
    }
  }

  @override
  Future<List<BackupEntry>> listBackups() async {
    final dir = Directory('$rootPath/backup');
    if (!await dir.exists()) return const [];
    final out = <BackupEntry>[];
    for (final e in await dir.list().toList()) {
      if (e is! File) continue;
      final name = e.uri.pathSegments.last;
      final m = RegExp(r'^(\w+)_(\d+)_(.+)$').firstMatch(name);
      if (m == null) continue;
      out.add(
        BackupEntry(
          path: e.path,
          kind: m.group(1)!,
          fileName: m.group(3)!,
          time: DateTime.fromMillisecondsSinceEpoch(int.parse(m.group(2)!)),
          bytes: await e.length(),
        ),
      );
    }
    out.sort((a, b) => b.time.compareTo(a.time));
    return out;
  }

  /// 显式恢复：**允许在只读保护下执行**——读不懂当前文件时，这正是出口
  ///
  /// 四条硬要求（这是用户唯一的救命通道，不能自己出事）：
  /// 1. 先把所有备份读进内存并**逐份校验**：坏备份绝不能覆盖现在能用的数据
  /// 2. 恢复前给现有文件留字节级快照（编码损坏也救得回来）
  /// 3. 全部 stage 成功后才开始 commit；中途失败用快照回滚，不留半套状态
  /// 4. 任何读取/编码异常都包成 [StoreException]，绝不让异常穿到 UI
  @override
  Future<void> restoreBackup(List<BackupEntry> entries) {
    return _queue.run(() async {
      if (entries.isEmpty) return;

      // 1) 读 + 校验
      final plan = <(File target, String text)>[];
      for (final entry in entries) {
        final target = _targetFor(entry.fileName);
        final src = File(entry.path);
        if (!await src.exists()) {
          throw StoreException('备份文件已不存在：${entry.fileName}');
        }
        final String text;
        try {
          text = await src.readAsString();
        } on FileSystemException catch (e) {
          throw StoreException(
            '备份「${entry.fileName}」读不出来：${e.osError?.message ?? e.message}',
            cause: e,
          );
        } on FormatException catch (e) {
          throw StoreException(
            '备份「${entry.fileName}」编码损坏（不是 UTF-8 文本），已拒绝恢复，主文件未改动',
            cause: e,
          );
        }
        _validateBackup(entry.fileName, text);
        plan.add((target, text));
      }

      // 2) 快照（字节拷贝，坏编码也能原样救回）
      final snapshot = await _snapshotForRollback();

      // 3) 全部 stage → 逐个 commit；失败回滚
      for (final p in plan) {
        await stageString(p.$1, p.$2);
      }
      final committed = <File>[];
      try {
        for (final p in plan) {
          await commitStaged(p.$1);
          committed.add(p.$1);
        }
      } catch (e) {
        for (final target in committed) {
          // 注意：File 没有重写 == / hashCode，必须按 path 查表，
          // 否则拿不到快照就会误判成"原本不存在"而把文件删掉（真的会丢数据）
          final copy = snapshot[target.path];
          try {
            if (copy == null) {
              if (await target.exists()) await target.delete();
            } else {
              await copyOver(copy, target);
            }
          } on FileSystemException {
            // 尽力回滚：至少要保住能保的文件
          }
        }
        rethrow;
      }

      // 4) 终检
      for (final p in plan) {
        await _verify(p.$1, p.$2);
      }
    });
  }

  /// 备份内容必须过一遍与正常载入**同一套**校验，否则拒绝恢复
  void _validateBackup(String fileName, String text) {
    switch (fileName) {
      case 'base_course.txt':
        _ensureSize(text, baseFile);
        _ensureReadable(text, baseFile);
        final issues = auditBaseLines(text).issues;
        if (issues.isNotEmpty) {
          throw StoreException(
            '备份「$fileName」有 ${issues.length} 行读不出来'
            '（第${issues.first.line}行：${issues.first.message}），已拒绝恢复，主文件未改动',
          );
        }
      case 'course_patch.txt':
        _ensureSize(text, patchFile);
        _ensureReadable(text, patchFile);
        final issues = auditPatchLines(text).issues;
        if (issues.isNotEmpty) {
          throw StoreException(
            '备份「$fileName」有 ${issues.length} 行读不出来'
            '（第${issues.first.line}行：${issues.first.message}），已拒绝恢复，主文件未改动',
          );
        }
      case 'exam_note.txt':
        _ensureSize(text, examFile);
        _ensureReadable(text, examFile);
        final issues = auditExamLines(text).issues;
        if (issues.isNotEmpty) {
          throw StoreException(
            '备份「$fileName」有 ${issues.length} 行读不出来，已拒绝恢复，主文件未改动',
          );
        }
      case 'time_config.ini':
        _ensureSize(text, timeConfigFile);
      default:
        throw StoreException('未知的备份文件：$fileName');
    }
  }

  /// 恢复前给现有文件留一份字节快照；返回 `目标路径 → 快照文件`（null = 原本不存在）
  ///
  /// 按**路径字符串**做键：`File` 不重写 `==`，用 File 当 Map key 会查不到。
  Future<Map<String, File?>> _snapshotForRollback() async {
    final dir = Directory('$rootPath/backup');
    if (!await dir.exists()) await dir.create(recursive: true);
    final ts = DateTime.now().millisecondsSinceEpoch;
    final out = <String, File?>{};
    for (final target in [baseFile, patchFile, examFile, timeConfigFile]) {
      if (!await target.exists()) {
        out[target.path] = null;
        continue;
      }
      final copy = File('${dir.path}/before-restore_${ts}_${_name(target)}');
      try {
        await copyOver(target, copy);
        out[target.path] = copy;
      } on FileSystemException catch (e) {
        throw StoreException(
          '恢复前无法备份现有 ${_name(target)}（${e.osError?.message ?? e.message}），'
          '为了不把它写坏，已取消本次恢复',
          cause: e,
        );
      }
    }
    return out;
  }

  File _targetFor(String fileName) => switch (fileName) {
    'base_course.txt' => baseFile,
    'course_patch.txt' => patchFile,
    'exam_note.txt' => examFile,
    'time_config.ini' => timeConfigFile,
    _ => throw StoreException('未知的备份文件：$fileName'),
  };

  @override
  Future<String> archiveSemester(String semesterName) {
    // 归档也在写队列里：避免归档复制过程中有保存落盘，导致快照里 base 与 patch 不是同一代
    return _queue.run(() async {
      // 学期名来自输入框：消毒后再当目录名，返回实际用到的名字给界面显示
      final seg = safeSegment(semesterName, fallback: 'archive');
      // ★ 同名归档**绝不覆盖**：旧归档是不可再生的历史快照。
      //   已存在就加时间戳后缀（界面会把实际目录名显示出来）。
      var dirName = seg;
      var d = Directory('$rootPath/archive/$dirName');
      while (await d.exists()) {
        _archiveSeq++;
        dirName = '$seg-${DateTime.now().millisecondsSinceEpoch}-$_archiveSeq';
        d = Directory('$rootPath/archive/$dirName');
      }
      try {
        await d.create(recursive: true);
        if (await baseFile.exists()) {
          await baseFile.copy('${d.path}/base_course.txt');
        }
        if (await patchFile.exists()) {
          await patchFile.copy('${d.path}/course_patch.txt');
        }
        if (await examFile.exists()) {
          await examFile.copy('${d.path}/exam_note.txt');
        }
        if (await timeConfigFile.exists()) {
          await timeConfigFile.copy('${d.path}/time_config.ini');
        }
      } on FileSystemException catch (e) {
        throw StoreException(
          '归档失败：${e.osError?.message ?? e.message}',
          cause: e,
        );
      }
      return dirName;
    });
  }

  @override
  Future<void> archiveExpiredPatches(List<Patch> expired) async {
    if (expired.isEmpty) return;
    final d = Directory('$rootPath/archive/expired');
    await d.create(recursive: true);
    final f = File(
      '${d.path}/expired_${DateTime.now().millisecondsSinceEpoch}.txt',
    );
    await atomicWriteString(f, expired.map(patchToLine).join('\n'));
  }

  @override
  Future<void> isolateCorruptLines(
    String content, {
    required String sourceFile,
  }) async {
    await _quarantine(content.split('\n'), sourceFile);
  }

  // ---------------- 插件（导入规则） ----------------

  Directory get pluginDir => Directory('$rootPath/plugins');

  /// 列出插件文件（按文件名排序 → 导入时按这个顺序尝试）
  ///
  /// 插件不是用户数据：坏编码/读不出来的单个文件**跳过**即可，
  /// 绝不能因此把课表锁成只读（那会让"装错一个插件"变成"整个 App 不能用"）。
  @override
  Future<List<PluginFile>> loadPlugins() async {
    final d = pluginDir;
    if (!await d.exists()) return const [];
    final out = <PluginFile>[];
    final files = (await d.list().toList()).whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      if (!f.path.toLowerCase().endsWith('.json')) continue;
      try {
        out.add(PluginFile(_name(f), await f.readAsString()));
      } on FileSystemException {
        continue;
      } on FormatException {
        continue; // 非 UTF-8：跳过，不动主数据
      }
    }
    return out;
  }

  @override
  Future<void> writePlugin({required String id, required String text}) {
    // 插件写入也排队（避免两次导入交错）；不受只读锁限制：
    // 只读锁保护的是用户课表，插件是独立的小文件。
    return _queue.run(() async {
      final d = pluginDir;
      if (!await d.exists()) await d.create(recursive: true);
      final name = '${safeSegment(id, fallback: 'plugin')}.json';
      await atomicWriteString(File('${d.path}/$name'), text);
    });
  }

  @override
  Future<void> deletePluginFile(String name) {
    return _queue.run(() async {
      // 只允许删 plugins/ 下的 .json：文件名一律消毒，防越界删除
      if (!name.toLowerCase().endsWith('.json')) {
        throw StoreException('不是插件文件：$name');
      }
      final seg = safeSegment(name.substring(0, name.length - 5), fallback: 'plugin');
      final f = File('${pluginDir.path}/$seg.json');
      if (await f.exists()) await f.delete();
    });
  }

  /// 把读不回来的**原始行**另存到 `corrupt/`
  ///
  /// 返回副本路径（给界面提示用）。只写新文件，不动用户数据，
  /// 所以不受只读锁限制——读不懂的时候更需要先留现场。
  Future<String?> _quarantine(List<String> rawLines, String sourceFile) async {
    if (rawLines.isEmpty) return null;
    try {
      final d = Directory('$rootPath/corrupt');
      await d.create(recursive: true);
      final seg = safeSegment(sourceFile, fallback: 'unknown.txt');
      final f = File('${d.path}/${DateTime.now().millisecondsSinceEpoch}_$seg');
      await atomicWriteString(f, rawLines.join('\n'));
      return f.path;
    } on FileSystemException {
      // 隔离失败不能阻断加载：至少要能把课表打开
      return null;
    } on StoreException {
      return null;
    }
  }

  // ---------------- 外观 mod（背景/主题/卡片样式） ----------------

  File get appearanceFile => File('$rootPath/appearance.json');

  /// 外观不是用户数据：读坏了只回退默认外观并提示，绝不因此锁只读
  @override
  Future<String?> loadAppearance() async {
    final f = appearanceFile;
    if (!await f.exists()) return null;
    try {
      return await f.readAsString();
    } on FileSystemException {
      return null;
    } on FormatException {
      return null; // 非 UTF-8：当作没装外观
    }
  }

  @override
  Future<void> saveAppearance(String json) {
    return _writable(() async {
      await atomicWriteString(appearanceFile, json);
    });
  }

  @override
  Future<void> clearAppearance() {
    return _writable(() async {
      if (await appearanceFile.exists()) await appearanceFile.delete();
    });
  }

  // ---------------- 交互插件 ----------------

  File get interactionsFile => File('$rootPath/interactions.json');

  @override
  Future<String?> loadInteractions() async {
    final f = interactionsFile;
    if (!await f.exists()) return null;
    try {
      return await f.readAsString();
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> saveInteractions(String json) {
    return _writable(() async {
      await atomicWriteString(interactionsFile, json);
    });
  }

  @override
  Future<void> clearInteractions() {
    return _writable(() async {
      if (await interactionsFile.exists()) await interactionsFile.delete();
    });
  }

  // ---------------- 界面插件（Tab / 页面 / 输出） ----------------

  File get uiFile => File('$rootPath/ui.json');

  @override
  Future<String?> loadUi() async {
    final f = uiFile;
    if (!await f.exists()) return null;
    try {
      return await f.readAsString();
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> saveUi(String json) {
    return _writable(() async {
      await atomicWriteString(uiFile, json);
    });
  }

  @override
  Future<void> clearUi() {
    return _writable(() async {
      if (await uiFile.exists()) await uiFile.delete();
    });
  }

  // ---------------- 内部工具 ----------------

  /// 回滚点读取：文件不存在 → null；存在但读不出来 → 中止本次写入
  ///
  /// 以前用它的是 `_readQuietly`：读失败和"文件不存在"都返回 null，
  /// 于是 saveAll 在没有回滚点的情况下照样覆盖 —— 出事时无法恢复。
  Future<String?> _readForRollback(File f) async {
    if (!await f.exists()) return null;
    try {
      return await f.readAsString();
    } on FileSystemException catch (e) {
      throw StoreException(
        '无法读取 ${_name(f)}（${e.osError?.message ?? e.message}），'
        '为安全起见已取消本次写入',
        cause: e,
      );
    } on FormatException catch (e) {
      lockReadOnly('${_name(f)} 编码损坏');
      throw StoreException(
        '${_name(f)} 编码损坏，为安全起见已取消本次写入',
        cause: e,
      );
    }
  }

  /// 写前再看一眼目标文件的版本：只读锁是个**状态**，没 load 过就不会被置上
  ///
  /// 少了这一步，任何"没读过就写"的路径都会把 v2 文件按 v1 覆盖掉，
  /// 保护就退化成"取决于上一次读没读过"。
  Future<void> _guardNoFutureVersion(File f) async {
    if (!await f.exists()) return;
    String head;
    try {
      final raf = await f.open();
      try {
        final bytes = await raf.read(1024);
        head = utf8.decode(bytes, allowMalformed: true);
      } finally {
        await raf.close();
      }
    } on FileSystemException {
      return; // 读不出来交给原子写的失败路径，不在这里吞掉判断
    }
    final h = parseFormatHeader(head);
    if (h.isSupported) return;
    lockReadOnly('${_name(f)} 格式为 v${h.version}，本 App 只支持到 v$kFormatVersion');
    throw StoreReadOnlyException(
      '${_name(f)} 是 v${h.version} 格式（本 App 只支持到 v$kFormatVersion），已拒绝写入',
    );
  }

  Future<void> _verify(File f, String expected) async {
    final got = await f.readAsString();
    if (got != expected) {
      throw StoreException('落盘校验失败：${_name(f)} 内容与预期不一致');
    }
  }

  String _name(File f) =>
      f.uri.pathSegments.isEmpty ? f.path : f.uri.pathSegments.last;
}
