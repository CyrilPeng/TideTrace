part of 'plugin_sdk.dart';

const _artifactLimit = 64 * 1024;
const _indexLimit = 4 * 1024 * 1024;
const _equality = DeepCollectionEquality();
final _control = RegExp(
  r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069\ud800-\udfff]',
  unicode: true,
);

void _check(bool valid, String code, String field, String message) {
  if (!valid) throw PluginProblem(code, field, message);
}

void _size(int length, int limit) {
  _check(length > 0 && length <= limit, 'SIZE', r'$', '文件须为 1–$limit 字节');
}

Uint8List _copyBytes(List<int> bytes, int limit) {
  _size(bytes.length, limit);
  if (bytes is! Uint8List && bytes.any((byte) => byte < 0 || byte > 255)) {
    throw const PluginProblem('JSON', r'$', '文件包含无效字节');
  }
  return Uint8List.fromList(bytes).asUnmodifiableView();
}

Json _decode(List<int> bytes, {int limit = _artifactLimit}) {
  _size(bytes.length, limit);
  const invalid = PluginProblem('JSON', r'$', '请提供无 BOM 的 UTF-8 JSON 对象');
  if (bytes.length >= 3 &&
      bytes[0] == 239 &&
      bytes[1] == 187 &&
      bytes[2] == 191) {
    throw invalid;
  }
  try {
    final text = utf8.decode(bytes);
    _checkKeys(text);
    final value = jsonDecode(
      text,
      reviver: (key, value) {
        if (value is num && !value.isFinite) throw invalid;
        return value;
      },
    );
    if (value is! Json) throw invalid;
    return value;
  } on FormatException {
    throw invalid;
  }
}

void _checkKeys(String text) {
  final stack = <Set<String>?>[];
  for (var offset = 0; offset < text.length; offset++) {
    final unit = text.codeUnitAt(offset);
    if (unit == 123 || unit == 91) {
      _check(stack.length < 32, 'JSON', r'$', 'JSON 嵌套过深');
      stack.add(unit == 123 ? <String>{} : null);
    } else if (unit == 125 || unit == 93) {
      if (stack.isEmpty) throw const FormatException();
      stack.removeLast();
    } else if (unit == 34) {
      final start = offset;
      offset++;
      while (offset < text.length && text.codeUnitAt(offset) != 34) {
        if (text.codeUnitAt(offset) == 92) offset++;
        offset++;
      }
      if (offset >= text.length) throw const FormatException();
      final keys = stack.lastOrNull;
      if (keys == null) continue;
      var next = offset + 1;
      while (next < text.length && text.codeUnitAt(next) <= 32) {
        next++;
      }
      if (next < text.length && text.codeUnitAt(next) == 58) {
        final key = jsonDecode(text.substring(start, offset + 1)) as String;
        _check(keys.add(key), 'JSON', r'$', 'JSON 对象包含重复字段');
      }
    }
  }
}

Json _fields(
  Object? value,
  String field,
  Set<String> required, [
  Set<String> optional = const {},
]) {
  if (value is! Json) throw PluginProblem('SHAPE', field, '需要 JSON 对象');
  for (final name in required) {
    _check(value.containsKey(name), 'SHAPE', field, '缺少字段 $name');
  }
  _check(
    value.keys.every((key) => required.contains(key) || optional.contains(key)),
    'SHAPE',
    field,
    '包含未开放字段，请按 v1 模板修改',
  );
  return value;
}

String _label(Object? value, String field, int max) {
  if (value is! String ||
      value.isEmpty ||
      value.trim() != value ||
      value.runes.length > max ||
      _control.hasMatch(value)) {
    throw PluginProblem('TEXT', field, '需要 1–$max 字的单行文本，移除首尾空白和控制字符');
  }
  return value;
}

int _integer(Object? value, String field, {int max = 1}) {
  if (value is! int || value < 1 || value > max) {
    throw PluginProblem('RANGE', field, '需要 1–$max 的整数');
  }
  return value;
}

List<String> _choices(Object? value, String field, List<String> options) {
  if (value is! List ||
      value.isEmpty ||
      value.length > options.length ||
      !value.every(options.contains) ||
      value.toSet().length != value.length) {
    throw PluginProblem('CHOICE', field, '请从 ${options.join('、')} 中选择，不能为空或重复');
  }
  return List<String>.unmodifiable(value);
}

final _versionPattern = RegExp(
  r'^(?:0|[1-9][0-9]{0,3})(?:\.(?:0|[1-9][0-9]{0,3})){2}$',
);
int _versionOrder(String version, [String field = 'version']) {
  _check(
    _versionPattern.hasMatch(version),
    'VERSION',
    field,
    '请使用三段数字版本，例如 1.0.0',
  );
  return version
      .split('.')
      .fold(0, (total, part) => total * 10000 + int.parse(part));
}

final _idPattern = RegExp(
  r'^[a-z][a-z0-9]*(?:-[a-z0-9]+)*(?:\.[a-z][a-z0-9]*(?:-[a-z0-9]+)*)+$',
);
final _reservedId = RegExp(r'^(?:con|prn|aux|nul|com[0-9]|lpt[0-9])\.');

String _pluginId(Object? value) {
  final id = _label(value, 'manifest.id', 80);
  _check(
    _idPattern.hasMatch(id) && !_reservedId.hasMatch(id),
    'ID',
    'manifest.id',
    '请使用可移植的点分小写标识，例如 demo.byline',
  );
  return id;
}

final class PluginManifest {
  static const platformsV1 = ['android', 'ios', 'windows', 'macos', 'linux'];
  static const licensesV1 = [
    'MIT',
    'Apache-2.0',
    'BSD-2-Clause',
    'BSD-3-Clause',
    'GPL-3.0-only',
  ];
  static const _keys = {
    'id',
    'version',
    'name',
    'description',
    'author',
    'license',
    'kind',
    'sdkVersion',
    'minHostVersion',
    'maxHostVersion',
    'platforms',
    'permissions',
    'changes',
  };

  PluginManifest._(this._data, this.platforms, this.permissions);

  factory PluginManifest.fromJson(Json json) => PluginManifest._parse(json);

  factory PluginManifest._parse(Object? value) {
    final data = _fields(value, 'manifest', _keys);
    _pluginId(data['id']);
    _versionOrder(data.str('version'), 'manifest.version');
    _label(data['name'], 'manifest.name', 50);
    _label(data['description'], 'manifest.description', 200);
    _label(data['author'], 'manifest.author', 80);
    _label(data['changes'], 'manifest.changes', 300);
    _check(
      licensesV1.contains(data['license']),
      'LICENSE',
      'manifest.license',
      '请选用支持的开放许可 SPDX 标识',
    );
    _integer(data['sdkVersion'], 'manifest.sdkVersion');
    final min = _versionOrder(
      data.str('minHostVersion'),
      'manifest.minHostVersion',
    );
    final max = _versionOrder(
      data.str('maxHostVersion'),
      'manifest.maxHostVersion',
    );
    _check(min < max, 'VERSION', 'manifest.maxHostVersion', '兼容区间上界须大于下界');
    final platforms = _choices(
      data['platforms'],
      'manifest.platforms',
      platformsV1,
    );
    final kind = data.str('kind');
    _check(
      kind == 'share' || kind == 'theme',
      'KIND',
      'manifest.kind',
      '仅支持 theme 和 share',
    );
    final permissions = _choices(
      data['permissions'],
      'manifest.permissions',
      const ['theme.apply', 'article.title', 'article.author', 'article.url'],
    );
    final expected = kind == 'theme'
        ? ['theme.apply']
        : [
            'article.title',
            if (permissions.contains('article.author')) 'article.author',
            'article.url',
          ];
    _check(
      _samePermissions(permissions, expected),
      'PERMISSION',
      'manifest.permissions',
      '权限与类型不符',
    );
    return PluginManifest._(
      {...data, 'platforms': platforms, 'permissions': permissions},
      platforms,
      permissions,
    );
  }

  final Json _data;
  final List<String> platforms;
  final List<String> permissions;
  String get id => _data.str('id');
  String get version => _data.str('version');
  String get name => _data.str('name');
  String get description => _data.str('description');
  String get author => _data.str('author');
  String get license => _data.str('license');
  String get kind => _data.str('kind');
  int get sdkVersion => _data.integer('sdkVersion');
  String get minHostVersion => _data.str('minHostVersion');
  String get maxHostVersion => _data.str('maxHostVersion');
  String get changes => _data.str('changes');
  String get _key => '$id@$version';
  Json toJson() => {
    ..._data,
    'platforms': [...platforms],
    'permissions': [...permissions],
  };
}

bool _samePermissions(Iterable<String> actual, List<String> expected) {
  final values = actual.toList();
  return values.length == expected.length &&
      values.toSet().containsAll(expected);
}
