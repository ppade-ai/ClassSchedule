/// App 私有文件目录（零插件方案）
/// 真机：Kotlin MethodChannel 返回 filesDir（App 沙箱，无需任何权限）
/// 测试/桌面：systemTemp 兜底
///
/// ★ 真机上**绝不允许**回落到系统临时目录：Android 里 `systemTemp` 通常是
///   不可写或随时被系统清理的缓存目录。以前通道一失败就静默落到那里，
///   结果是「数据写进了缓存 → 重启就没」或者干脆永远停在加载中。
library;

import 'dart:io';

import 'package:flutter/services.dart';

import 'store_error.dart';

class AppPaths {
  static String? _filesDir;

  /// 测试专用覆写（优先于 MethodChannel）
  static String? overrideForTest;

  /// 测试重置（清缓存）
  static void resetForTest() {
    _filesDir = null;
  }

  static Future<String> filesDir() async {
    if (_filesDir != null) return _filesDir!;
    if (overrideForTest != null) {
      _filesDir = overrideForTest;
      return _filesDir!;
    }
    try {
      const ch = MethodChannel('kebiao/storage');
      final p = await ch.invokeMethod<String>('filesDir');
      if (p != null && p.isNotEmpty) {
        _filesDir = p;
        return p;
      }
      if (Platform.isAndroid) {
        throw const StoreException(
          '拿不到 App 私有目录（系统通道没有返回路径）。为保护数据，已停止读写',
        );
      }
    } on MissingPluginException {
      // 非 Android 环境（桌面/测试）：走 systemTemp
    } on PlatformException catch (e) {
      if (Platform.isAndroid) {
        throw StoreException(
          '拿不到 App 私有目录：${e.message ?? e.code}。为保护数据，已停止读写',
          cause: e,
        );
      }
    }
    final tmp = Directory.systemTemp.createTempSync('kebiao_app');
    _filesDir = tmp.path;
    return _filesDir!;
  }
}
