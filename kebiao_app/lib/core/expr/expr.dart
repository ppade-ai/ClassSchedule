/// 封闭表达式求值器（插件用的 `when` 条件）
///
/// 为什么不用 Dart 的 `eval`：那等于让插件跑代码——本地数据安全立刻归零。
/// 这里是一个**只有白名单能力**的小求值器：
/// - 没有函数调用（除下列内置纯函数）、没有赋值、没有循环、不能访问文件/网络
/// - 标识符必须来自调用方声明的上下文（加载期就能校验拼写错误）
/// - 长度、节点数都有硬上限，杜绝"一个表达式把 UI 卡死"
///
/// 语法（够用且好读）：
/// ```
///   weekday == 1 && period <= 2
///   name in "高等数学,大学物理"
///   week % 2 == 0
///   !(remark == "") || len(name) > 4
/// ```
library;

/// 内置纯函数白名单（都不带副作用）
const Set<String> kExprFunctions = {'len', 'upper', 'lower', 'num'};

/// 表达式源码上限
const int kMaxExprLength = 300;

/// 语法树节点上限（防止构造巨型表达式）
const int kMaxExprNodes = 128;

/// 解析结果
class ExprCompileResult {
  final ExprProgram? program;

  /// 错误信息（人话，带位置）
  final String? error;

  const ExprCompileResult.ok(this.program) : error = null;
  const ExprCompileResult.fail(this.error) : program = null;

  bool get ok => program != null;
}

/// 编译好的表达式（不可变，可缓存）
class ExprProgram {
  final String source;

  // ignore: library_private_types_in_public_api
  final _Node root;

  ExprProgram._(this.source, this.root);

  /// 在给定上下文里求值；返回 bool 或错误
  ///
  /// 上下文里没有的键在**编译期**就会被拒绝，所以这里不会"静默当成 null"。
  ExprEvalResult evalBool(Map<String, Object?> ctx) {
    try {
      final v = root.eval(ctx);
      if (v is bool) return ExprEvalResult.ok(v);
      return ExprEvalResult.fail('表达式结果是「${_typeName(v)}」，不是 true/false');
    } on _ExprRuntimeError catch (e) {
      return ExprEvalResult.fail(e.message);
    }
  }
}

class ExprEvalResult {
  final bool? value;
  final String? error;

  const ExprEvalResult.ok(this.value) : error = null;
  const ExprEvalResult.fail(this.error) : value = null;

  bool get ok => value != null;
}

/// 编译表达式
///
/// [allowedKeys] 是允许出现的标识符（含点路径，如 `course.name`）。
ExprCompileResult compileExpr(
  String source, {
  required Set<String> allowedKeys,
}) {
  final src = source.trim();
  if (src.isEmpty) return const ExprCompileResult.fail('表达式是空的');
  if (src.length > kMaxExprLength) {
    return ExprCompileResult.fail('表达式太长（上限 $kMaxExprLength 字符）');
  }
  try {
    // 注意：词法错误在 _Parser 构造里抛出，必须一起包在 try 里
    final p = _Parser(src, allowedKeys);
    final root = p.parseAll();
    return ExprCompileResult.ok(ExprProgram._(src, root));
  } on _ExprSyntaxError catch (e) {
    return ExprCompileResult.fail(e.message);
  }
}

// ---------------------------------------------------------------- 词法

enum _Tk { num, str, ident, op, lparen, rparen, comma, end }

class _Token {
  final _Tk kind;
  final String text;
  final int pos;
  const _Token(this.kind, this.text, this.pos);
}

class _Lexer {
  final String s;
  int i = 0;
  _Lexer(this.s);

  List<_Token> run() {
    final out = <_Token>[];
    while (i < s.length) {
      final c = s[i];
      if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
        i++;
        continue;
      }
      if (c == '(') {
        out.add(_Token(_Tk.lparen, c, i++));
        continue;
      }
      if (c == ')') {
        out.add(_Token(_Tk.rparen, c, i++));
        continue;
      }
      if (c == ',') {
        out.add(_Token(_Tk.comma, c, i++));
        continue;
      }
      if (c == '"' || c == "'") {
        final quote = c;
        final start = i++;
        final buf = StringBuffer();
        var closed = false;
        while (i < s.length) {
          final d = s[i];
          if (d == '\\' && i + 1 < s.length) {
            buf.write(s[i + 1]);
            i += 2;
            continue;
          }
          if (d == quote) {
            i++;
            closed = true;
            break;
          }
          buf.write(d);
          i++;
        }
        if (!closed) throw _ExprSyntaxError('位置 $start：字符串没有闭合的引号');
        out.add(_Token(_Tk.str, buf.toString(), start));
        continue;
      }
      final two = i + 1 < s.length ? s.substring(i, i + 2) : '';
      if (const ['==', '!=', '<=', '>=', '&&', '||'].contains(two)) {
        out.add(_Token(_Tk.op, two, i));
        i += 2;
        continue;
      }
      if (const ['<', '>', '!', '+', '-', '*', '/', '%'].contains(c)) {
        out.add(_Token(_Tk.op, c, i++));
        continue;
      }
      final num = RegExp(r'^\d+(\.\d+)?').firstMatch(s.substring(i));
      if (num != null) {
        out.add(_Token(_Tk.num, num.group(0)!, i));
        i += num.group(0)!.length;
        continue;
      }
      final id = RegExp(r'^[A-Za-z_\u4e00-\u9fa5][A-Za-z0-9_.\u4e00-\u9fa5]*')
          .firstMatch(s.substring(i));
      if (id != null) {
        out.add(_Token(_Tk.ident, id.group(0)!, i));
        i += id.group(0)!.length;
        continue;
      }
      throw _ExprSyntaxError('位置 $i：看不懂字符「$c」');
    }
    out.add(_Token(_Tk.end, '', s.length));
    return out;
  }
}

// ---------------------------------------------------------------- 语法

class _Parser {
  final List<_Token> t;
  final Set<String> allowedKeys;
  int p = 0;
  int nodes = 0;

  _Parser(String src, this.allowedKeys) : t = _Lexer(src).run();

  _Token get cur => t[p];

  void _bump() {
    if (p < t.length - 1) p++;
  }

  void _count() {
    if (++nodes > kMaxExprNodes) {
      throw _ExprSyntaxError('表达式过于复杂（节点上限 $kMaxExprNodes）');
    }
  }

  _Node parseAll() {
    final n = _or();
    if (cur.kind != _Tk.end) {
      throw _ExprSyntaxError('位置 ${cur.pos}：多余的内容「${cur.text}」');
    }
    return n;
  }

  bool _isOp(String s) => cur.kind == _Tk.op && cur.text == s;

  _Node _or() {
    var left = _and();
    while (_isOp('||')) {
      _bump();
      _count();
      left = _BinOp('||', left, _and());
    }
    return left;
  }

  _Node _and() {
    var left = _not();
    while (_isOp('&&')) {
      _bump();
      _count();
      left = _BinOp('&&', left, _not());
    }
    return left;
  }

  _Node _not() {
    if (_isOp('!')) {
      _bump();
      _count();
      return _UnOp('!', _not());
    }
    return _cmp();
  }

  _Node _cmp() {
    final left = _add();
    final isIn = cur.kind == _Tk.ident && cur.text == 'in';
    if (isIn ||
        (cur.kind == _Tk.op &&
            const ['==', '!=', '<', '<=', '>', '>='].contains(cur.text))) {
      final op = cur.text;
      final pos = cur.pos;
      _bump();
      _count();
      return _BinOp(op, left, _add(), pos: pos);
    }
    return left;
  }

  _Node _add() {
    var left = _mul();
    while (_isOp('+') || _isOp('-')) {
      final op = cur.text;
      _bump();
      _count();
      left = _BinOp(op, left, _mul());
    }
    return left;
  }

  _Node _mul() {
    var left = _unary();
    while (_isOp('*') || _isOp('/') || _isOp('%')) {
      final op = cur.text;
      _bump();
      _count();
      left = _BinOp(op, left, _unary());
    }
    return left;
  }

  _Node _unary() {
    if (_isOp('-')) {
      _bump();
      _count();
      return _UnOp('-', _unary());
    }
    return _primary();
  }

  _Node _primary() {
    final tk = cur;
    switch (tk.kind) {
      case _Tk.num:
        _bump();
        _count();
        return _Lit(double.parse(tk.text));
      case _Tk.str:
        _bump();
        _count();
        return _Lit(tk.text);
      case _Tk.lparen:
        _bump();
        final inner = _or();
        if (cur.kind != _Tk.rparen) {
          throw _ExprSyntaxError('位置 ${cur.pos}：缺少右括号');
        }
        _bump();
        return inner;
      case _Tk.ident:
        _bump();
        if (tk.text == 'true') return _Lit(true);
        if (tk.text == 'false') return _Lit(false);
        if (tk.text == 'null') return _Lit(null);
        if (cur.kind == _Tk.lparen) {
          if (!kExprFunctions.contains(tk.text)) {
            throw _ExprSyntaxError('不支持函数「${tk.text}」');
          }
          _bump();
          final args = <_Node>[];
          if (cur.kind != _Tk.rparen) {
            args.add(_or());
            while (cur.kind == _Tk.comma) {
              _bump();
              args.add(_or());
            }
          }
          if (cur.kind != _Tk.rparen) {
            throw _ExprSyntaxError('位置 ${cur.pos}：${tk.text} 的参数少一个右括号');
          }
          _bump();
          _count();
          return _Call(tk.text, args);
        }
        if (!allowedKeys.contains(tk.text)) {
          throw _ExprSyntaxError(
            '不知道「${tk.text}」是什么（可用：${allowedKeys.take(12).join(' / ')}'
            '${allowedKeys.length > 12 ? ' …' : ''}）',
          );
        }
        _count();
        return _Var(tk.text);
      default:
        throw _ExprSyntaxError('位置 ${tk.pos}：表达式不完整');
    }
  }
}

// ---------------------------------------------------------------- 求值

class _ExprSyntaxError implements Exception {
  final String message;
  _ExprSyntaxError(this.message);
}

class _ExprRuntimeError implements Exception {
  final String message;
  _ExprRuntimeError(this.message);
}

abstract class _Node {
  Object? eval(Map<String, Object?> ctx);
}

class _Lit extends _Node {
  final Object? v;
  _Lit(this.v);
  @override
  Object? eval(Map<String, Object?> ctx) => v;
}

class _Var extends _Node {
  final String name;
  _Var(this.name);
  @override
  Object? eval(Map<String, Object?> ctx) => ctx[name];
}

class _UnOp extends _Node {
  final String op;
  final _Node a;
  _UnOp(this.op, this.a);
  @override
  Object? eval(Map<String, Object?> ctx) {
    final v = a.eval(ctx);
    if (op == '!') {
      if (v is! bool) throw _ExprRuntimeError('「!」需要 true/false，得到 ${_typeName(v)}');
      return !v;
    }
    final n = _asNum(v);
    return -n;
  }
}

class _BinOp extends _Node {
  final String op;
  final _Node a;
  final _Node b;
  final int pos;
  _BinOp(this.op, this.a, this.b, {this.pos = 0});

  @override
  Object? eval(Map<String, Object?> ctx) {
    if (op == '&&') {
      final l = a.eval(ctx);
      if (l is! bool) throw _ExprRuntimeError('「&&」左边需要 true/false，得到 ${_typeName(l)}');
      if (!l) return false;
      final r = b.eval(ctx);
      if (r is! bool) throw _ExprRuntimeError('「&&」右边需要 true/false，得到 ${_typeName(r)}');
      return r;
    }
    if (op == '||') {
      final l = a.eval(ctx);
      if (l is! bool) throw _ExprRuntimeError('「||」左边需要 true/false，得到 ${_typeName(l)}');
      if (l) return true;
      final r = b.eval(ctx);
      if (r is! bool) throw _ExprRuntimeError('「||」右边需要 true/false，得到 ${_typeName(r)}');
      return r;
    }

    final l = a.eval(ctx);
    final r = b.eval(ctx);

    switch (op) {
      case '==':
        return _looseEq(l, r);
      case '!=':
        return !_looseEq(l, r);
      case '<':
      case '<=':
      case '>':
      case '>=':
        final cmp = _compare(l, r);
        return switch (op) {
          '<' => cmp < 0,
          '<=' => cmp <= 0,
          '>' => cmp > 0,
          _ => cmp >= 0,
        };
      case 'in':
        if (r is String) {
          return r.split(',').map((e) => e.trim()).contains('$l');
        }
        throw _ExprRuntimeError('「in」右边需要 "a,b,c" 这种字符串');
      case '+':
        if (l is num && r is num) return l + r;
        return '${_str(l)}${_str(r)}';
      case '-':
        return _asNum(l) - _asNum(r);
      case '*':
        return _asNum(l) * _asNum(r);
      case '/':
        final d = _asNum(r);
        if (d == 0) throw _ExprRuntimeError('除数是 0');
        return _asNum(l) / d;
      case '%':
        final d = _asNum(r);
        if (d == 0) throw _ExprRuntimeError('取余的除数是 0');
        return _asNum(l) % d;
    }
    throw _ExprRuntimeError('不支持的运算符「$op」');
  }
}

class _Call extends _Node {
  final String fn;
  final List<_Node> args;
  _Call(this.fn, this.args);

  @override
  Object? eval(Map<String, Object?> ctx) {
    List<Object?> a() => args.map((e) => e.eval(ctx)).toList();
    switch (fn) {
      case 'len':
        _need(1);
        final v = a().first;
        if (v is String) return v.length;
        if (v is List) return v.length;
        return _str(v).length;
      case 'upper':
        _need(1);
        return _str(a().first).toUpperCase();
      case 'lower':
        _need(1);
        return _str(a().first).toLowerCase();
      case 'num':
        _need(1);
        final v = a().first;
        if (v is num) return v;
        final d = double.tryParse(_str(v).trim());
        if (d == null) throw _ExprRuntimeError('num() 无法把「$v」变成数字');
        return d;
    }
    throw _ExprRuntimeError('不支持函数「$fn」');
  }

  void _need(int n) {
    if (args.length != n) {
      throw _ExprRuntimeError('$fn() 需要 $n 个参数，给了 ${args.length} 个');
    }
  }
}

double _asNum(Object? v) {
  if (v is num) return v.toDouble();
  if (v is String) {
    final d = double.tryParse(v.trim());
    if (d != null) return d;
  }
  throw _ExprRuntimeError('需要一个数字，得到 ${_typeName(v)}');
}

String _str(Object? v) => v == null ? '' : '$v';

String _typeName(Object? v) => switch (v) {
      null => '空值',
      bool() => 'true/false',
      num() => '数字',
      String() => '文字',
      _ => v.runtimeType.toString(),
    };

bool _looseEq(Object? a, Object? b) {
  if (a is num && b is num) return a == b;
  if (a is bool && b is bool) return a == b;
  if (a == null || b == null) return a == b;
  // 数字与文字混比：按数字比（表格里 "1" 与 1 应视为相等）
  final an = a is num ? a.toDouble() : double.tryParse('$a');
  final bn = b is num ? b.toDouble() : double.tryParse('$b');
  if (an != null && bn != null) return an == bn;
  return '$a' == '$b';
}

int _compare(Object? a, Object? b) {
  final an = a is num ? a.toDouble() : double.tryParse('$a');
  final bn = b is num ? b.toDouble() : double.tryParse('$b');
  if (an != null && bn != null) return an.compareTo(bn);
  return '$a'.compareTo('$b');
}
