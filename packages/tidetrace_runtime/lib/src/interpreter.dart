part of '../tidetrace_runtime.dart';

enum _Missing { value }

bool _truthy(Object? value) => switch (value) {
  null || _Missing.value || false || 0 || '' => false,
  _ => true,
};

Never _wrongType() => throw const ScriptException('type');

num _finite(num number) {
  if (!number.isFinite) _wrongType();
  if (number.abs() <= 9007199254740991 && number == number.truncate()) {
    return number.toInt();
  }
  return number;
}

final class _Interpreter {
  _Interpreter(this.budget, Object? input) : values = [input];

  final _Budget budget;
  final List<Object?> values;

  Object? run(List<_Expression> program) {
    for (final declaration in program.take(program.length - 1)) {
      values.add(value(declaration));
    }
    return value(program.last);
  }

  Object? value(_Expression expression) {
    budget.enter();
    try {
      return expression(this);
    } finally {
      budget.leave();
    }
  }

  List<Object?> array(List<_Expression> entries) {
    budget.array(entries.length);
    return [for (final entry in entries) value(entry)];
  }

  Map<String, Object?> object(Map<String, _Expression> fields) {
    budget.object(fields.length);
    return {for (final field in fields.entries) field.key: value(field.value)};
  }

  Object? read(Object? target, Object? key) {
    if (key is! String && key is! num) _wrongType();
    if (key is String) {
      budget.scan(key.length);
      if (_blockedKeys.contains(key)) throw const ScriptException('denied');
    }
    if (target is Map<String, Object?>) {
      final name = _string(key);
      return target.containsKey(name) ? target[name] : _Missing.value;
    }
    final length = switch (target) {
      String text => text.length,
      List<Object?> items => items.length,
      _ => _wrongType(),
    };
    if (key == 'length') return length;
    final int? index;
    if (key is String) {
      index = key.length <= 10 ? int.tryParse(key) : null;
      if (index == null || index.toString() != key) return _Missing.value;
    } else if (key is num && key >= 0 && key < length && key.toInt() == key) {
      index = key.toInt();
    } else {
      return _Missing.value;
    }
    if (index < 0 || index >= length) return _Missing.value;
    if (target is String) {
      budget.text(1);
      return target[index];
    }
    return (target as List<Object?>)[index];
  }

  List<Object?> transform(
    Object? target,
    _Expression body, {
    required bool filter,
    required bool withIndex,
  }) {
    if (target is! List<Object?>) _wrongType();
    budget.array(target.length);
    final output = <Object?>[];
    final outer = values.length;
    for (var index = 0; index < target.length; index++) {
      budget.charge();
      final item = target[index];
      values.add(item);
      if (withIndex) values.add(index);
      final result = value(body);
      values.length = outer;
      if (!filter || _truthy(result)) output.add(filter ? item : result);
    }
    return output;
  }

  Object convert(String name, Object? operand) => switch (name) {
    'String' => _string(operand),
    'Number' => _number(operand),
    'Boolean' => _truthy(operand),
    _ => throw const ScriptException('denied'),
  };

  String _string(Object? operand) {
    if (operand is String) return operand;
    budget.text(32);
    if (operand is num) {
      final text = _finite(operand).toString();
      return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
    }
    return switch (operand) {
      _Missing.value => 'undefined',
      null => 'null',
      bool flag => flag.toString(),
      _ => _wrongType(),
    };
  }

  num _number(Object? operand) {
    if (operand is num) return operand;
    if (operand == null) return 0;
    if (operand is bool) return operand ? 1 : 0;
    if (operand is! String) _wrongType();
    budget.text(operand.length);
    final text = operand.trim();
    if (text.isEmpty) return 0;
    return _finite(double.tryParse(text) ?? _wrongType());
  }

  Object unary(String operator, Object? operand) => switch (operator) {
    '!' => !_truthy(operand),
    '+' => _number(operand),
    '-' => _finite(-_number(operand).toDouble()),
    _ => _wrongType(),
  };

  Object? binary(String operator, _Expression left, _Expression right) {
    final first = value(left);
    switch (operator) {
      case '&&':
        return _truthy(first) ? value(right) : first;
      case '||':
        return _truthy(first) ? first : value(right);
      case '??':
        return first == null || first == _Missing.value ? value(right) : first;
    }
    final second = value(right);
    if (operator == '+' && (first is String || second is String)) {
      final prefix = _string(first);
      final suffix = _string(second);
      budget.text(prefix.length + suffix.length);
      return prefix + suffix;
    }
    if (first is String && second is String) {
      budget.scan(first.length + second.length);
    }
    if (operator == '===') return first == second;
    if (operator == '!==') return first != second;
    if (first is String && second is String) {
      final order = first.compareTo(second);
      return switch (operator) {
        '<' => order < 0,
        '<=' => order <= 0,
        '>' => order > 0,
        '>=' => order >= 0,
        _ => _wrongType(),
      };
    }
    if (first is! num || second is! num) _wrongType();
    final lhs = first.toDouble();
    final rhs = second.toDouble();
    return switch (operator) {
      '<' => lhs < rhs,
      '<=' => lhs <= rhs,
      '>' => lhs > rhs,
      '>=' => lhs >= rhs,
      '+' => _finite(lhs + rhs),
      '-' => _finite(lhs - rhs),
      '*' => _finite(lhs * rhs),
      '/' => _finite(lhs / rhs),
      '%' => _finite(lhs.remainder(rhs)),
      _ => _wrongType(),
    };
  }

  Object call(Object? target, String method, List<_Expression> arguments) {
    final args = array(arguments);
    if (method == 'slice') return _slice(target, args);
    if (method == 'join' && target is List<Object?>) {
      final separator = args.isEmpty || args.first == _Missing.value
          ? ','
          : _string(args.first);
      return _join(target, separator);
    }
    if (target is! String) _wrongType();
    if (method == 'trim') {
      budget.text(target.length);
      return target.trim();
    }
    if (method == 'toLowerCase' || method == 'toUpperCase') {
      budget.text(target.length * 3);
      return method == 'toLowerCase'
          ? target.toLowerCase()
          : target.toUpperCase();
    }
    if (args.length != 1 || args.first is! String) _wrongType();
    final search = args.first as String;
    budget.scan(target.length + search.length);
    switch (method) {
      case 'includes':
        if (search.length > target.length) return false;
        budget.scan((target.length - search.length + 1) * search.length);
        return target.contains(search);
      case 'startsWith':
        return target.startsWith(search);
      case 'endsWith':
        return target.endsWith(search);
      default:
        _wrongType();
    }
  }

  Object _slice(Object? target, List<Object?> args) {
    final length = switch (target) {
      String text => text.length,
      List<Object?> items => items.length,
      _ => _wrongType(),
    };
    int bound(Object? position) {
      if (position is! num) _wrongType();
      final index = position.clamp(-length, length).toInt();
      return index < 0 ? length + index : index;
    }

    final start = args.isEmpty ? 0 : bound(args.first);
    final end = args.length < 2
        ? length
        : bound(args.last).clamp(start, length);
    if (target is String) {
      budget.text(end - start);
      return target.substring(start, end);
    }
    budget.array(end - start);
    budget.charge(steps: end - start);
    return (target as List<Object?>).sublist(start, end);
  }

  String _join(List<Object?> items, String separator) {
    if (items.isEmpty) return '';
    budget.text(separator.length * (items.length - 1));
    budget.array(items.length);
    final parts = <String>[];
    for (final item in items) {
      final part = item == null || item == _Missing.value ? '' : _string(item);
      budget.text(part.length);
      parts.add(part);
    }
    return parts.join(separator);
  }
}
