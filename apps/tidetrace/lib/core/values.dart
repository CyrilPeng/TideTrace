import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'package:intl/intl.dart';

typedef Json = Map<String, dynamic>;

Json jsonObject(Object? value, [String name = '记录']) {
  if (value is Json) return value;
  throw FormatException('$name 格式不正确');
}

Json readObject(String raw, {int limit = 4 * 1024 * 1024}) {
  if (raw.length > limit) throw const FormatException('文件超出大小限制');
  return jsonObject(jsonDecode(raw));
}

extension Fields on Json {
  String str(String field, [String fallback = '']) =>
      this[field] is String ? this[field] as String : fallback;

  String require(String field, {int limit = 4096}) {
    final value = str(field);
    if (value.trim().isEmpty || value.length > limit) {
      throw FormatException('缺少有效字段：$field');
    }
    return value;
  }

  int integer(String field, [int fallback = 0]) =>
      this[field] is int ? this[field] as int : fallback;

  int positive(String field) {
    final value = integer(field);
    if (value <= 0) throw FormatException('无效的序号：$field');
    return value;
  }

  double decimal(String field, [double fallback = 0]) =>
      this[field] is num ? (this[field] as num).toDouble() : fallback;

  bool flag(String field, [bool fallback = false]) =>
      this[field] is bool ? this[field] as bool : fallback;

  Json record(String field) => this[field] is Json ? this[field] as Json : {};

  List<Json> objects(String field, {bool required = false}) {
    final value = this[field];
    if (!required && value == null) return [];
    if (value is! List) throw FormatException('$field 需要列表');
    return value.map((entry) => jsonObject(entry, field)).toList();
  }

  List<String> strings(String field) => this[field] is List
      ? (this[field] as List).whereType<String>().toList()
      : [];

  DateTime? time(String key) => parseTime(str(key));

  DateTime requiredTime(String key) =>
      time(key) ?? (throw FormatException('日期或时区无效：$key'));

  bool active(DateTime now) {
    final start = time('starts_at');
    final end = time('ends_at');
    return start != null &&
        end != null &&
        !now.isBefore(start) &&
        now.isBefore(end);
  }
}

final _timestamp = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})[Tt]([01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:[Zz]|[+-](?:[01]\d|2[0-3]):[0-5]\d)$',
);

DateTime? parseTime(String value) {
  final match = _timestamp.firstMatch(value);
  if (match == null) return null;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  if (month < 1 ||
      month > 12 ||
      day < 1 ||
      day > DateTime.utc(year, month + 1, 0).day) {
    return null;
  }
  return DateTime.tryParse(value.toUpperCase())?.toUtc();
}

String localTime(DateTime? date, {bool clock = true, bool year = false}) {
  if (date == null) return '待核实';
  final pattern = year ? 'yyyy.MM.dd' : 'M 月 d 日';
  return DateFormat(clock ? '$pattern HH:mm' : pattern).format(date.toLocal());
}

String zoneLabel(DateTime date) {
  final offset = date.toLocal().timeZoneOffset;
  final minutes = offset.inMinutes.abs();
  return 'UTC${offset.isNegative ? '−' : '+'}${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
}

String stamp(DateTime date) => date.toUtc().toIso8601String();

String stableId(String input) => sha256.convert(utf8.encode(input)).toString();

String freshId() {
  final random = Random.secure();
  return base64Url.encode(List.generate(18, (index) => random.nextInt(256)));
}

final _identifier = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

String identifier(String value) {
  if (!_identifier.hasMatch(value)) throw const FormatException('内容标识无效');
  return value;
}

Uri? webUri(String? value, {bool allowHttp = false, bool local = false}) {
  if (value == null ||
      value.length > 8192 ||
      value.contains(RegExp(r'[\x00-\x20\\]'))) {
    return null;
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.authority.contains('@')) {
    return null;
  }
  final loop =
      local && const ['localhost', '127.0.0.1', '::1'].contains(uri.host);
  if (uri.scheme != 'https' && !(uri.scheme == 'http' && (allowHttp || loop))) {
    return null;
  }
  if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) return null;
  return uri;
}

Uri requireWeb(String value, {bool allowHttp = false, bool local = false}) =>
    webUri(value, allowHttp: allowHttp, local: local) ??
    (throw const FormatException('请使用不含账号密码的有效 HTTPS 地址'));

String publicError(Object error) {
  if (error is FormatException) {
    if (error.source == null && error.message.length <= 160) {
      return error.message;
    }
    return '无法解析数据，请检查输入的格式';
  }
  if (error is UserProblem) return error.message;
  return '暂时无法完成此操作，请稍后重试';
}

class UserProblem implements Exception {
  const UserProblem(this.message);
  final String message;
  @override
  String toString() => message;
}
