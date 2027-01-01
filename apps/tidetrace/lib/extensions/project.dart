part of 'plugin_sdk.dart';

const _paper = <String, dynamic>{
  'seed': '#885032',
  'background': '#FFF5E5',
  'text': '#392B24',
  'fontSize': 18,
  'lineHeight': 1.8,
};
final _color = RegExp(r'^#[0-9a-fA-F]{6}$');
final _token = RegExp(r'\{(title|author|url)\}');
final _directive = RegExp(
  r'[{}<>]|://|(?:javascript|data|file|mailto):',
  caseSensitive: false,
);

void _range(Object? value, String field, num min, num max) {
  _check(
    value is num && value.isFinite && value >= min && value <= max,
    'RANGE',
    field,
    '取值范围为 $min–$max',
  );
}

double _luminance(String color) {
  double linear(int start) {
    final channel =
        int.parse(color.substring(start, start + 2), radix: 16) / 255;
    if (channel <= 0.04045) return channel / 12.92;
    return math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * linear(1) + 0.7152 * linear(3) + 0.0722 * linear(5);
}

Json _theme(Object? value) {
  final theme = _fields(
    value,
    'theme',
    {'seed'},
    {'background', 'text', 'fontSize', 'lineHeight'},
  );
  for (final field in ['seed', 'background', 'text']) {
    if (theme.containsKey(field)) {
      _check(
        _color.hasMatch(theme.str(field)),
        'COLOR',
        'theme.$field',
        '请使用 #RRGGBB 颜色值',
      );
    }
  }
  if (theme.containsKey('fontSize')) {
    _range(theme['fontSize'], 'theme.fontSize', 12, 32);
  }
  if (theme.containsKey('lineHeight')) {
    _range(theme['lineHeight'], 'theme.lineHeight', 1.2, 2.4);
  }
  final paper = _luminance(theme.str('background', '#FFFFFF'));
  final ink = _luminance(theme.str('text', '#202124'));
  final contrast =
      (math.max(paper, ink) + 0.05) / (math.min(paper, ink) + 0.05);
  _check(contrast >= 4.5, 'CONTRAST', 'theme.text', '正文与背景的对比度须至少 4.5:1');
  return Map<String, dynamic>.unmodifiable(theme);
}

List<String> _sharePermissions(String template) {
  _check(
    template.isNotEmpty && template.runes.length <= 500,
    'TEMPLATE',
    'share.template',
    '模板长度须为 1–500 字',
  );
  final literals = template.replaceAll(_token, '').replaceAll('\n', '');
  _check(
    !_control.hasMatch(literals) &&
        !_directive.hasMatch(literals) &&
        !template.contains(r'${'),
    'TEMPLATE',
    'share.template',
    '只接受纯文本和 {title}、{author}、{url}',
  );
  _check(
    template.contains('{title}') && template.contains('{url}'),
    'PERMISSION',
    'share.template',
    '须同时包含 {title} 和 {url}',
  );
  return [
    'article.title',
    if (template.contains('{author}')) 'article.author',
    'article.url',
  ];
}

Uint8List _encodedProject(Json json) {
  try {
    final source = const JsonEncoder.withIndent('  ').convert(json);
    return utf8.encode('$source\n');
  } on JsonUnsupportedObjectError {
    throw const PluginProblem('JSON', r'$', '请使用有限数值和有效 JSON 参数');
  }
}

final class PluginProject {
  PluginProject._(this.bytes, this.manifest, this.theme, this.template)
    : digest = crypto.sha256.convert(bytes).toString();

  factory PluginProject.parse(List<int> source) {
    final bytes = _copyBytes(source, _artifactLimit);
    final json = _decode(bytes);
    _integer(json['schemaVersion'], 'schemaVersion');
    final manifest = PluginManifest._parse(json['manifest']);
    _fields(json, r'$', {'schemaVersion', 'manifest', manifest.kind});
    if (manifest.kind == 'theme') {
      return PluginProject._(bytes, manifest, _theme(json['theme']), null);
    }
    final share = _fields(json['share'], 'share', {'template'});
    final template = share.str('template');
    _check(
      _samePermissions(manifest.permissions, _sharePermissions(template)),
      'PERMISSION',
      'share.template',
      '占位符与权限须一一对应',
    );
    return PluginProject._(bytes, manifest, null, template);
  }

  factory PluginProject.fromJson(Json json) =>
      PluginProject.parse(_encodedProject(json));
  factory PluginProject.fromZip(List<int> bytes) =>
      PluginProject.parse(_unpack(bytes));
  static Future<PluginProject> read(String path) => _readProject(path);

  factory PluginProject.create(
    String kind, {
    String? id,
    String? name,
    String author = '示例作者',
    String license = 'MIT',
    String version = '1.0.0',
  }) {
    _check(
      kind == 'share' || kind == 'theme',
      'KIND',
      'manifest.kind',
      '请选择 theme 或 share',
    );
    final share = kind == 'share';
    return PluginProject.fromJson({
      'schemaVersion': 1,
      'manifest': {
        'id': id ?? 'workshop.$kind',
        'version': version,
        'name': name ?? (share ? '摘记' : '暖纸'),
        'description': share ? '将标题和原文链接排成纯文本。' : '暖色纸面和深色正文。',
        'author': author,
        'license': license,
        'kind': kind,
        'sdkVersion': 1,
        'minHostVersion': '1.0.0',
        'maxHostVersion': '2.0.0',
        'platforms': PluginManifest.platformsV1,
        'permissions': share
            ? ['article.title', 'article.url']
            : ['theme.apply'],
        'changes': '初始版本。',
      },
      if (share) 'share': {'template': '{title}\n{url}'} else 'theme': _paper,
    });
  }

  final Uint8List bytes;
  final String digest;
  final PluginManifest manifest;
  final Json? theme;
  final String? template;

  Json toJson() => {
    'schemaVersion': 1,
    'manifest': manifest.toJson(),
    if (theme != null)
      'theme': {...theme!}
    else
      'share': {'template': template},
  };

  Uint8List toZip() => _pack(bytes);
  Future<void> export(String path) => _exportProject(this, path);

  List<String> sampleShares() => [
    _render(
      title: '潮汐间的灯塔',
      author: '林舟',
      url: 'https://example.org/reading/tides',
    ),
    _render(title: '岸边的晨雾', url: 'https://example.org/reading/fog'),
  ];

  String _render({required String title, required String url, String? author}) {
    if (template == null) throw const PluginProblem('KIND', 'share', '请选择分享插件');
    _label(title, 'article.title', 500);
    _label(url, 'article.url', 2048);
    _check(
      !url.contains(RegExp(r'\s')) && webUri(url, allowHttp: true) != null,
      'URL',
      'article.url',
      '需要无凭据的 HTTP(S) 原文地址',
    );
    final credit = manifest.permissions.contains('article.author')
        ? author ?? ''
        : '';
    if (credit.isNotEmpty) _label(credit, 'article.author', 200);
    final values = {'title': title, 'url': url, 'author': credit};
    final output = <String>[];
    for (final line in template!.split('\n')) {
      if (credit.isEmpty &&
          line.contains('{author}') &&
          !line.contains('{title}') &&
          !line.contains('{url}')) {
        continue;
      }
      output.add(line.replaceAllMapped(_token, (match) => values[match[1]]!));
    }
    return output.join('\n');
  }

  PluginChanges changesFrom(PluginProject previous) {
    final before = previous.toJson();
    final after = toJson();
    final fields = <String>[];
    for (final group in ['manifest', 'theme', 'share']) {
      final old = before.record(group);
      final next = after.record(group);
      for (final key in {...old.keys, ...next.keys}) {
        if (!_equality.equals(old[key], next[key])) fields.add('$group.$key');
      }
    }
    return PluginChanges._(
      fields,
      previous.manifest.permissions,
      manifest.permissions,
    );
  }
}

final class PluginChanges {
  PluginChanges._(List<String> changed, List<String> before, List<String> after)
    : fields = List.unmodifiable(changed),
      added = List.unmodifiable(after.whereNot(before.contains)),
      removed = List.unmodifiable(before.whereNot(after.contains));

  final List<String> fields;
  final List<String> added;
  final List<String> removed;
  Json toJson() => {'fields': fields, 'added': added, 'removed': removed};
}
