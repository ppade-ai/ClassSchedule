/// 本地错误日志（不联网、不上传）
///
/// 为什么需要：release 包没有控制台，出了异常我这边什么也看不到，
/// 只能让用户"重装试试"。有本地日志，用户能复制一段文字过来。
///
/// 约束：
/// - 记录本身**绝不能抛异常**（否则异常处理器里再抛就死循环）
/// - 用**追加**而不是"读全文→改→写回"：FlutterError 与异步异常常常前后脚到达，
///   读改写的写法会让后写者用旧内容覆盖前一条（实测 20 条只剩 1 条）
library;

import 'dart:io';

import '../store/app_paths.dart';
import '../store/atomic_file.dart' show atomicWriteString;

class ErrorLog {
  /// 保留最近多少条
  static const int keepEntries = 20;

  /// 超过这个大小就裁掉旧的一半
  static const int maxBytes = 64 * 1024;

  static const String _sep = '------------------------------------------------';

  /// 进程内串行：避免两次裁剪交错，也避免同一时刻两个 append 抢文件
  static Future<void> _mutex = Future<void>.value();

  static Future<File> _file() async {
    final dir = Directory('${await AppPaths.filesDir()}/logs');
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/errors.log');
  }

  /// 记一条（永不抛异常）
  static Future<void> record(
    String source,
    Object error,
    StackTrace? stack,
  ) {
    final task = _mutex.then((_) => _record(source, error, stack));
    _mutex = task.catchError((_) {}); // 不让一次失败卡死后续
    return task;
  }

  static Future<void> _record(
    String source,
    Object error,
    StackTrace? stack,
  ) async {
    try {
      final f = await _file();
      final ts = DateTime.now().toIso8601String();
      final head = '[$ts][$source] $error';
      final body = stack == null ? head : '$head\n$stack';

      // 追加写入：不读旧内容，并发记录不会互相覆盖
      await f.writeAsString('$body\n$_sep\n', mode: FileMode.append, flush: true);

      // 只在超限时才裁剪（罕见路径），并用原子写，避免断电留下半截日志
      if (await f.length() <= maxBytes) return;
      final text = await f.readAsString();
      final parts = text.split(_sep);
      final keep = parts.length > keepEntries
          ? parts.sublist(parts.length - keepEntries)
          : parts;
      var out = keep.join(_sep);
      if (out.length > maxBytes) {
        out = out.substring(out.length - maxBytes ~/ 2);
      }
      await atomicWriteString(f, out);
    } catch (_) {
      // 日志失败不影响用户
    }
  }

  /// 读出全部内容（供"复制诊断信息"）
  static Future<String> read() async {
    try {
      final f = await _file();
      if (!await f.exists()) return '';
      return await f.readAsString();
    } catch (_) {
      return '';
    }
  }

  static Future<void> clear() async {
    try {
      final f = await _file();
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}
