/// 封闭模板（插件用的 `{占位符}` 文案）
///
/// 和表达式同一套上下文：占位符必须在调用方声明的白名单里，加载期就能报错。
/// 运行时缺少某个值不报错、直接当空串（插件作者换了文案不该让点击失效）。
library;

import 'expr.dart' show kMaxExprNodes;

/// 模板长度上限
const int kMaxTemplateLength = 500;

class TemplateCompileResult {
  final TextTemplate? template;
  final String? error;

  const TemplateCompileResult.ok(this.template) : error = null;
  const TemplateCompileResult.fail(this.error) : template = null;

  bool get ok => template != null;
}

/// 编译好的模板
class TextTemplate {
  final String source;
  final List<_Seg> _segs;

  TextTemplate._(this.source, this._segs);

  /// 渲染：`{course.name}` 取上下文里的同名键，缺了当空串
  String render(Map<String, Object?> ctx) {
    final buf = StringBuffer();
    for (final s in _segs) {
      buf.write(s.isVar ? (ctx[s.text] ?? '') : s.text);
    }
    return buf.toString();
  }

  /// 这个模板用到哪些键（界面可以据此说明"需要哪些数据"）
  Set<String> get keys =>
      _segs.where((s) => s.isVar).map((s) => s.text).toSet();
}

class _Seg {
  final String text;
  final bool isVar;
  const _Seg(this.text, this.isVar);
}

/// 编译模板；`{xxx}` 里的 xxx 必须在 [allowedKeys] 里
TemplateCompileResult compileTemplate(
  String source, {
  required Set<String> allowedKeys,
}) {
  if (source.isEmpty) return const TemplateCompileResult.fail('文案是空的');
  if (source.length > kMaxTemplateLength) {
    return TemplateCompileResult.fail('文案太长（上限 $kMaxTemplateLength 字符）');
  }

  final segs = <_Seg>[];
  final buf = StringBuffer();
  var i = 0;
  var vars = 0;

  void flush() {
    if (buf.isNotEmpty) {
      segs.add(_Seg(buf.toString(), false));
      buf.clear();
    }
  }

  while (i < source.length) {
    final c = source[i];
    if (c == '{') {
      final end = source.indexOf('}', i + 1);
      if (end < 0) {
        return TemplateCompileResult.fail('位置 $i：占位符缺少右花括号 }');
      }
      final key = source.substring(i + 1, end).trim();
      if (key.isEmpty) {
        return TemplateCompileResult.fail('位置 $i：占位符是空的');
      }
      if (!allowedKeys.contains(key)) {
        return TemplateCompileResult.fail(
          '占位符「{$key}」不认识（可用：${allowedKeys.take(12).join(' / ')}'
          '${allowedKeys.length > 12 ? ' …' : ''}）',
        );
      }
      if (++vars > kMaxExprNodes) {
        return TemplateCompileResult.fail('占位符太多（上限 $kMaxExprNodes 个）');
      }
      flush();
      segs.add(_Seg(key, true));
      i = end + 1;
      continue;
    }
    if (c == '}') {
      return TemplateCompileResult.fail('位置 $i：多了一个右花括号 }');
    }
    buf.write(c);
    i++;
  }
  flush();

  return TemplateCompileResult.ok(TextTemplate._(source, segs));
}
