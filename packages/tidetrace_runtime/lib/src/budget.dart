part of '../tidetrace_runtime.dart';

final class _Budget {
  _Budget(this.limits, this.clock)
    : _steps = limits.maxSteps,
      _bytes = limits.maxMemoryBytes {
    if (limits.maxSourceLength <= 0 ||
        limits.maxSourceLength > 65536 ||
        _steps <= 0 ||
        _steps > 2000000 ||
        _bytes <= 0 ||
        _bytes > 16 * 1024 * 1024 ||
        limits.timeout.isNegative ||
        limits.timeout > const Duration(seconds: 10)) {
      throw const ScriptException('invalidLimits');
    }
    checkTime();
  }

  final ScriptRuntime limits;
  final Stopwatch clock;
  int _steps;
  int _bytes;
  int _depth = 0;

  void checkTime() {
    if (clock.elapsedMicroseconds >= limits.timeout.inMicroseconds) {
      throw const ScriptException('timeout');
    }
  }

  void charge({int bytes = 0, int steps = 1}) {
    _bytes -= bytes;
    _steps -= steps;
    if (_bytes < 0) throw const ScriptException('memoryLimit');
    if (_steps < 0) throw const ScriptException('stepLimit');
    checkTime();
  }

  void scan(int length) => charge(steps: 1 + length ~/ 32);

  void text(int length) =>
      charge(bytes: 32 + length * 2, steps: 1 + length ~/ 32);

  void array(int length) => charge(bytes: 64 + 16 * length);

  void object(int length) => charge(bytes: 128 + 96 * length);

  void enter() {
    charge();
    if (++_depth > 64) throw const ScriptException('depthLimit');
  }

  void leave() => _depth--;

  Object? copyJson(Object? root, {required bool inputSide}) {
    final invalid = ScriptException(
      inputSide ? 'invalidInput' : 'invalidOutput',
    );
    final ancestors = Set<Object>.identity();

    Object? visit(Object? value) {
      enter();
      try {
        if (value == null || value is bool) return value;
        if (value is num && value.isFinite) return value;
        if (value is String) {
          text(value.length);
          return value;
        }
        if (!ancestors.add(value)) throw invalid;
        if (value is List<Object?>) {
          final length = value.length;
          array(length);
          final result = List<Object?>.filled(length, null);
          for (var index = 0; index < length; index++) {
            result[index] = visit(value[index]);
          }
          ancestors.remove(value);
          return result;
        }
        if (value is Map<Object?, Object?>) {
          final length = value.length;
          object(length);
          final result = <String, Object?>{};
          var count = 0;
          for (final entry in value.entries) {
            final key = entry.key;
            if (key is! String || ++count > length) throw invalid;
            text(key.length);
            result[key] = visit(entry.value);
          }
          if (result.length != length) throw invalid;
          ancestors.remove(value);
          return result;
        }
        throw invalid;
      } finally {
        leave();
      }
    }

    return visit(root);
  }
}
