import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart' show CancelToken;
import 'package:tidetrace_runtime/tidetrace_runtime.dart';

import '../core/edition.dart';
import '../core/network.dart';
import '../core/values.dart';

part 'cancellation.dart';
part 'definitions.dart';
part 'fixtures.dart';
part 'host.dart';
part 'reader.dart';
part 'repository.dart';
part 'scaffold.dart';

final class SourceProblem extends UserProblem {
  const SourceProblem(this.code, this.field, super.message);

  final String code;
  final String? field;

  @override
  String toString() => '$code · ${field ?? '-'} · $message';
}

Never _fail(String code, String field, String message) =>
    throw SourceProblem(code, field, message);

void _check(bool condition, String code, String field, String message) {
  if (!condition) _fail(code, field, message);
}

Json _object(Object? value, String field) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    _check(
      value.keys.every((key) => key is String),
      'FORMAT',
      field,
      '对象字段名须为字符串',
    );
    return value.map((key, value) => MapEntry(key as String, value));
  }
  return _fail('FORMAT', field, '需要 JSON 对象');
}

List<Object?> _array(Object? value, String field) {
  if (value is List) return value;
  return _fail('FORMAT', field, '需要 JSON 列表');
}

String _text(
  Json data,
  String field, {
  bool required = true,
  int limit = 4096,
}) {
  final value = data[field];
  if (value == null && !required) return '';
  _check(
    value is String && value.trim().isNotEmpty && value.length <= limit,
    'FORMAT',
    field,
    '字段缺失、为空或过长',
  );
  return value as String;
}

int _integer(Json data, String field) {
  final value = data[field];
  _check(value is int, 'FORMAT', field, '字段须为整数');
  return value as int;
}

String _digest(List<int> bytes) => crypto.sha256.convert(bytes).toString();

Uint8List _bytes(String value) => Uint8List.fromList(utf8.encode(value));

String _decode(Download download, String field) {
  try {
    return utf8.decode(download.bytes, allowMalformed: false);
  } on FormatException {
    return _fail('FORMAT', field, '响应须为有效 UTF-8');
  }
}

void _checkDepth(Object? value, int maximum, String field) {
  void visit(Object? current, int depth) {
    _check(depth <= maximum, 'LIMIT', field, 'JSON 嵌套深度超限');
    if (current is List) {
      for (final item in current) {
        visit(item, depth + 1);
      }
    } else if (current is Map) {
      for (final entry in current.entries) {
        _check(entry.key is String, 'FORMAT', field, '对象字段名须为字符串');
        visit(entry.value, depth + 1);
      }
    } else {
      _check(
        current == null ||
            current is String ||
            current is bool ||
            (current is num && current.isFinite),
        'FORMAT',
        field,
        '数据须为有限 JSON 值',
      );
    }
  }

  visit(value, 1);
}

Object? _json(String raw, String field, int maximumDepth) {
  final Object? value;
  try {
    value = jsonDecode(raw);
  } on FormatException {
    return _fail('FORMAT', field, 'JSON 语法无效');
  }
  _checkDepth(value, maximumDepth, field);
  return value;
}

final class SourceLimits {
  const SourceLimits({
    this.maxRepositoryBytes = 256 * 1024,
    this.maxDefinitionBytes = 128 * 1024,
    this.maxResponseBytes = 1024 * 1024,
    this.maxItemsPerPage = 100,
    this.maxJsonDepth = 32,
    this.requestTimeout = const Duration(seconds: 12),
    this.scriptTimeout = const Duration(seconds: 2),
    this.maxScriptBytes = 16384,
    this.maxScriptSteps = 200000,
    this.maxScriptMemoryBytes = 4 * 1024 * 1024,
  });

  final int maxRepositoryBytes;
  final int maxDefinitionBytes;
  final int maxResponseBytes;
  final int maxItemsPerPage;
  final int maxJsonDepth;
  final Duration requestTimeout;
  final Duration scriptTimeout;
  final int maxScriptBytes;
  final int maxScriptSteps;
  final int maxScriptMemoryBytes;

  void validate() {
    for (final value in [
      maxRepositoryBytes,
      maxDefinitionBytes,
      maxResponseBytes,
      maxItemsPerPage,
      maxJsonDepth,
      maxScriptBytes,
      maxScriptSteps,
      maxScriptMemoryBytes,
    ]) {
      _check(value > 0, 'LIMIT', 'limits', '资源限制须为正数');
    }
    _check(
      maxRepositoryBytes <= 4 * 1024 * 1024 &&
          maxDefinitionBytes <= 1024 * 1024 &&
          maxResponseBytes <= 16 * 1024 * 1024 &&
          maxItemsPerPage <= 1000 &&
          maxJsonDepth <= 64,
      'LIMIT',
      'limits',
      '资源限制超过宿主上限',
    );
    _check(
      !requestTimeout.isNegative &&
          requestTimeout > Duration.zero &&
          requestTimeout <= const Duration(minutes: 1),
      'LIMIT',
      'requestTimeout',
      '请求超时须为 1 毫秒至 60 秒',
    );
    _check(
      scriptTimeout > Duration.zero &&
          scriptTimeout <= const Duration(seconds: 10) &&
          maxScriptBytes <= 65536 &&
          maxScriptSteps <= 2000000 &&
          maxScriptMemoryBytes <= 16 * 1024 * 1024,
      'LIMIT',
      'script',
      '脚本资源限制超过运行时上限',
    );
  }

  ScriptRuntime _runtimeFor(String script, String field) {
    _check(
      utf8.encode(script).length <= maxScriptBytes,
      'LIMIT',
      field,
      '脚本源码超过大小限制',
    );
    return ScriptRuntime(
      maxSourceLength: maxScriptBytes,
      maxSteps: maxScriptSteps,
      maxMemoryBytes: maxScriptMemoryBytes,
      timeout: scriptTimeout,
    );
  }
}
