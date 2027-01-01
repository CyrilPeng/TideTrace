part of '../tidetrace_runtime.dart';

typedef _Expression = Object? Function(_Interpreter interpreter);

const _blockedKeys = {'constructor', 'prototype', '__proto__'};

final class _Parser {
  _Parser(this.lexer) : budget = lexer.budget, current = lexer.next();

  static const _precedence = {
    '??': 1,
    '||': 1,
    '&&': 2,
    '===': 3,
    '!==': 3,
    '<': 4,
    '<=': 4,
    '>': 4,
    '>=': 4,
    '+': 5,
    '-': 5,
    '*': 6,
    '/': 6,
    '%': 6,
  };
  static const _conversions = {'String', 'Number', 'Boolean'};
  static const _reserved = {
    'await',
    'break',
    'case',
    'catch',
    'class',
    'const',
    'continue',
    'debugger',
    'default',
    'delete',
    'do',
    'else',
    'enum',
    'export',
    'extends',
    'false',
    'finally',
    'for',
    'function',
    'if',
    'implements',
    'import',
    'in',
    'instanceof',
    'interface',
    'let',
    'new',
    'null',
    'package',
    'private',
    'protected',
    'public',
    'return',
    'static',
    'super',
    'switch',
    'this',
    'throw',
    'true',
    'try',
    'typeof',
    'var',
    'void',
    'while',
    'with',
    'yield',
    'arguments',
    'eval',
    ..._conversions,
  };
  static const _arity = {
    'trim': (0, 0),
    'toLowerCase': (0, 0),
    'toUpperCase': (0, 0),
    'includes': (1, 1),
    'startsWith': (1, 1),
    'endsWith': (1, 1),
    'slice': (0, 2),
    'join': (0, 1),
  };

  final _Lexer lexer;
  final _Budget budget;
  final _bindings = ['input'];
  _Token current;

  Never _syntax() => throw ScriptException('syntax', current.offset);

  _Token _advance() {
    final previous = current;
    current = lexer.next();
    return previous;
  }

  bool _take(String text) {
    if (current.kind == _Kind.string || current.text != text) return false;
    _advance();
    return true;
  }

  void _require(String text) {
    if (!_take(text)) _syntax();
  }

  String _binding() {
    if (current.kind != _Kind.name || _reserved.contains(current.text))
      _syntax();
    return _advance().text;
  }

  List<_Expression> parse() {
    final program = <_Expression>[];
    while (_take('const')) {
      final name = _binding();
      budget.charge(steps: _bindings.length);
      if (_bindings.contains(name)) _syntax();
      _require('=');
      program.add(_expression());
      _require(';');
      _bindings.add(name);
    }
    if (_take('return') && current.lineBreak) _syntax();
    program.add(_expression());
    _take(';');
    if (current.kind != _Kind.end) _syntax();
    return program;
  }

  _Expression _expression([int minimum = 1]) {
    budget.enter();
    try {
      var result = _prefix();
      var nullish = false;
      var logical = false;
      while (current.kind == _Kind.symbol) {
        final precedence = _precedence[current.text];
        if (precedence == null || precedence < minimum) break;
        final operator = _advance().text;
        nullish |= operator == '??';
        logical |= operator == '&&' || operator == '||';
        if (logical && nullish) _syntax();
        final left = result;
        final right = _expression(operator == '??' ? 3 : precedence + 1);
        result = (machine) => machine.binary(operator, left, right);
      }
      if (minimum == 1 && _take('?')) {
        final condition = result;
        final positive = _expression();
        _require(':');
        final negative = _expression();
        return (machine) => machine.value(
          _truthy(machine.value(condition)) ? positive : negative,
        );
      }
      return result;
    } finally {
      budget.leave();
    }
  }

  _Expression _prefix() {
    if (current.kind == _Kind.symbol &&
        const {'+', '-', '!'}.contains(current.text)) {
      final operator = _advance().text;
      final operand = _expression(7);
      return (machine) => machine.unary(operator, machine.value(operand));
    }
    var result = _primary();
    while (true) {
      final target = result;
      if (_take('.')) {
        if (current.kind != _Kind.name) _syntax();
        final field = _key();
        if (_take('(')) {
          result = _method(target, field);
        } else {
          result = (machine) => machine.read(machine.value(target), field.text);
        }
      } else if (_take('[')) {
        final index = _expression();
        _require(']');
        result = (machine) =>
            machine.read(machine.value(target), machine.value(index));
      } else {
        return result;
      }
    }
  }

  _Expression _primary() {
    if (_take('(')) {
      final inner = _expression();
      _require(')');
      return inner;
    }
    if (_take('[')) {
      final entries = _sequence(']');
      return (machine) => machine.array(entries);
    }
    if (_take('{')) {
      final fields = <String, _Expression>{};
      if (!_take('}')) {
        do {
          final key = _key().text;
          if (fields.containsKey(key)) _syntax();
          _require(':');
          fields[key] = _expression();
        } while (_take(',') &&
            !(current.kind == _Kind.symbol && current.text == '}'));
        _require('}');
      }
      return (machine) => machine.object(fields);
    }
    final token = current;
    if (token.kind == _Kind.string) {
      _advance();
      return (machine) => token.text;
    }
    if (token.kind == _Kind.number) {
      _advance();
      final number = _finite(double.parse(token.text));
      return (machine) => number;
    }
    if (token.kind != _Kind.name) _syntax();
    final name = _advance().text;
    if (name == 'null') return (machine) => null;
    if (name == 'true' || name == 'false') return (machine) => name == 'true';
    if (_conversions.contains(name)) {
      _require('(');
      final argument = _expression();
      _require(')');
      return (machine) => machine.convert(name, machine.value(argument));
    }
    budget.charge(steps: _bindings.length);
    final slot = _bindings.lastIndexOf(name);
    if (slot < 0) throw ScriptException('denied', token.offset);
    return (machine) => machine.values[slot];
  }

  _Token _key() {
    if (current.kind != _Kind.name && current.kind != _Kind.string) _syntax();
    if (_blockedKeys.contains(current.text)) {
      throw ScriptException('denied', current.offset);
    }
    return _advance();
  }

  List<_Expression> _sequence(String close) {
    final entries = <_Expression>[];
    if (!_take(close)) {
      do {
        entries.add(_expression());
      } while (_take(',') &&
          !(current.kind == _Kind.symbol && current.text == close));
      _require(close);
    }
    return entries;
  }

  _Expression _method(_Expression target, _Token field) {
    final name = field.text;
    if (name == 'map' || name == 'filter') {
      final parenthesized = _take('(');
      final element = _binding();
      final index = parenthesized && _take(',') ? _binding() : null;
      if (index == element) _syntax();
      if (parenthesized) _require(')');
      if (current.lineBreak) _syntax();
      _require('=>');
      if (current.kind == _Kind.symbol && current.text == '{') _syntax();
      final originalLength = _bindings.length;
      _bindings.add(element);
      if (index != null) _bindings.add(index);
      final body = _expression();
      _bindings.length = originalLength;
      _require(')');
      return (machine) => machine.transform(
        machine.value(target),
        body,
        filter: name == 'filter',
        withIndex: index != null,
      );
    }
    final arity = _arity[name];
    if (arity == null) throw ScriptException('denied', field.offset);
    final arguments = _sequence(')');
    if (arguments.length < arity.$1 || arguments.length > arity.$2) _syntax();
    return (machine) => machine.call(machine.value(target), name, arguments);
  }
}
