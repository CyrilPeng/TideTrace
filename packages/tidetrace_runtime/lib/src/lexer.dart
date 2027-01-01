part of '../tidetrace_runtime.dart';

enum _Kind { name, number, string, symbol, end }

final class _Token {
  const _Token(this.kind, this.text, this.offset, this.lineBreak);

  final _Kind kind;
  final String text;
  final int offset;
  final bool lineBreak;
}

final class _Lexer {
  _Lexer(this.source, this.budget);

  static final _whitespace = RegExp(r'\s+');
  static final _newline = RegExp(r'[\n\r\u2028\u2029]');
  static final _identifier = RegExp(r'[A-Za-z_$][A-Za-z0-9_$]*');
  static final _decimal = RegExp(
    r'(?:(?:0|[1-9][0-9]*)(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?',
  );
  static final _symbol = RegExp(
    r'===|!==|=>|<=|>=|&&|\|\||\?\?|\+\+|--|[+*/%!=<>(){}\[\].,;:?-]',
  );
  static final _hex = RegExp(r'[0-9A-Fa-f]{4}');
  static final _patterns = [
    (_identifier, _Kind.name),
    (_decimal, _Kind.number),
    (_symbol, _Kind.symbol),
  ];

  final String source;
  final _Budget budget;
  int position = 0;

  _Token next() {
    budget.charge(bytes: 192);
    final spaces = _whitespace.matchAsPrefix(source, position);
    var lineBreak = false;
    if (spaces != null) {
      budget.text(spaces.end - position);
      lineBreak = _newline.hasMatch(spaces[0]!);
      position = spaces.end;
    }
    final start = position;
    if (start == source.length) return _Token(_Kind.end, '', start, lineBreak);
    final first = source[start];
    if (first == '"' || first == "'") {
      return _Token(_Kind.string, _string(first), start, lineBreak);
    }
    for (final (pattern, kind) in _patterns) {
      final match = pattern.matchAsPrefix(source, start);
      if (match != null) {
        position = match.end;
        budget.text(position - start);
        return _Token(kind, match[0]!, start, lineBreak);
      }
    }
    throw ScriptException('syntax', start);
  }

  String _string(String quote) {
    final start = position++;
    final buffer = StringBuffer();
    while (position < source.length) {
      budget.charge(bytes: 6);
      final character = source[position++];
      if (character == quote) return buffer.toString();
      if (_newline.hasMatch(character)) break;
      if (character != '\\') {
        buffer.write(character);
        continue;
      }
      if (position == source.length) break;
      final escape = source[position++];
      if (escape == 'u') {
        final hex = _hex.matchAsPrefix(source, position);
        if (hex == null) throw ScriptException('syntax', position);
        buffer.writeCharCode(int.parse(hex[0]!, radix: 16));
        position = hex.end;
      } else {
        buffer.write(switch (escape) {
          '\\' || '/' || '"' || "'" => escape,
          'b' => '\b',
          'f' => '\f',
          'n' => '\n',
          'r' => '\r',
          't' => '\t',
          _ => throw ScriptException('syntax', position - 1),
        });
      }
    }
    throw ScriptException('syntax', start);
  }
}
