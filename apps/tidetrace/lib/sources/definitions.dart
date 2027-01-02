part of 'source_sdk.dart';

final class SourceVersion implements Comparable<SourceVersion> {
  const SourceVersion._(this.major, this.minor, this.patch, this.text);

  factory SourceVersion.parse(String value) {
    final match = RegExp(
      r'^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$',
    ).firstMatch(value);
    _check(match != null, 'VERSION', 'version', '版本须为 major.minor.patch');
    return SourceVersion._(
      int.parse(match![1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
      value,
    );
  }

  final int major;
  final int minor;
  final int patch;
  final String text;

  @override
  int compareTo(SourceVersion other) {
    final byMajor = major.compareTo(other.major);
    if (byMajor != 0) return byMajor;
    final byMinor = minor.compareTo(other.minor);
    return byMinor != 0 ? byMinor : patch.compareTo(other.patch);
  }

  @override
  bool operator ==(Object other) =>
      other is SourceVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => text;
}

final class SourceManifest {
  SourceManifest._({
    required this.id,
    required this.name,
    required this.author,
    required this.version,
    required this.sdkVersion,
    required this.minHostVersion,
    required this.maxHostVersion,
    required this.runtime,
    required this.domains,
    required this.capabilities,
  });

  factory SourceManifest.parse(Json data) {
    _check(
      data['kind'] == 'source' && data['schema_version'] == 1,
      'FORMAT',
      'kind',
      '不是受支持的 Source SDK v1 定义',
    );
    final id = _sourceIdentifier(_text(data, 'id', limit: 128), 'id');
    _check(
      !const {'official', 'sample', 'feed'}.contains(id.toLowerCase()),
      'IDENTITY',
      'id',
      '来源标识不能使用保留身份',
    );
    final version = SourceVersion.parse(_text(data, 'version', limit: 32));
    final sdk = _integer(data, 'sdk_version');
    _check(sdk > 0, 'COMPATIBILITY', 'sdk_version', 'SDK 版本须为正整数');
    final minimum = SourceVersion.parse(_text(data, 'min_host_version'));
    final maximumText = data['max_host_version'];
    final maximum = maximumText == null
        ? null
        : SourceVersion.parse(_text(data, 'max_host_version'));
    _check(
      maximum == null || minimum.compareTo(maximum) < 0,
      'COMPATIBILITY',
      'max_host_version',
      '宿主版本上限须大于下限',
    );
    final runtime = _text(data, 'runtime', limit: 16);
    _check(
      runtime == 'json' || runtime == 'script',
      'FORMAT',
      'runtime',
      '运行路线只能是 json 或 script',
    );
    final domains = <String>{};
    for (final raw in _array(data['domains'], 'domains')) {
      _check(raw is String, 'FORMAT', 'domains', '域名须为 origin 字符串');
      final origin = _origin(raw as String, 'domains');
      _check(domains.add(origin), 'FORMAT', 'domains', '域名不能重复');
    }
    final capabilities = <String>{};
    for (final raw in _array(data['capabilities'], 'capabilities')) {
      _check(
        raw is String && const {'list', 'pagination', 'detail'}.contains(raw),
        'FORMAT',
        'capabilities',
        '能力不受支持',
      );
      _check(
        capabilities.add(raw as String),
        'FORMAT',
        'capabilities',
        '能力不能重复',
      );
    }
    _check(
      capabilities.contains('list'),
      'FORMAT',
      'capabilities',
      '来源至少须声明 list 能力',
    );
    _check(domains.isNotEmpty, 'FORMAT', 'domains', '来源至少声明一个访问域名');
    return SourceManifest._(
      id: id,
      name: _text(data, 'name', limit: 200),
      author: _text(data, 'author', limit: 200),
      version: version,
      sdkVersion: sdk,
      minHostVersion: minimum,
      maxHostVersion: maximum,
      runtime: runtime,
      domains: Set.unmodifiable(domains),
      capabilities: Set.unmodifiable(capabilities),
    );
  }

  final String id;
  final String name;
  final String author;
  final SourceVersion version;
  final int sdkVersion;
  final SourceVersion minHostVersion;
  final SourceVersion? maxHostVersion;
  final String runtime;
  final Set<String> domains;
  final Set<String> capabilities;

  bool get scripted => runtime == 'script';

  Json toJson() => {
    'kind': 'source',
    'schema_version': 1,
    'id': id,
    'name': name,
    'author': author,
    'version': version.text,
    'sdk_version': sdkVersion,
    'min_host_version': minHostVersion.text,
    if (maxHostVersion != null) 'max_host_version': maxHostVersion!.text,
    'runtime': runtime,
    'domains': domains.toList()..sort(),
    'capabilities': capabilities.toList()..sort(),
  };
}

final class SourceDefinition {
  SourceDefinition._({
    required this.manifest,
    required this.list,
    required this.detail,
    required this.listScript,
    required this.detailScript,
    required this.mapping,
    required this.bytes,
  }) : digest = _digest(bytes);

  factory SourceDefinition.parse(List<int> bytes, {int? maximumDepth}) {
    final raw = () {
      try {
        return utf8.decode(bytes, allowMalformed: false);
      } on FormatException {
        return _fail('FORMAT', 'definition', '定义须为有效 UTF-8');
      }
    }();
    final data = _object(
      _json(raw, 'definition', maximumDepth ?? 32),
      'definition',
    );
    final manifest = SourceManifest.parse(data);
    Json? list;
    Json? detail;
    String? listScript;
    String? detailScript;
    Json mapping = const {};
    list = _object(data['list'], 'list');
    detail = data['detail'] == null ? null : _object(data['detail'], 'detail');
    _endpoint(list, 'list', mappingRequired: !manifest.scripted);
    if (detail != null) {
      _endpoint(detail, 'detail', mappingRequired: false);
    }
    if (manifest.scripted) {
      listScript = _text(data, 'list_script', limit: 65536);
      if (data['detail_script'] != null) {
        detailScript = _text(data, 'detail_script', limit: 65536);
      }
      _check(data['mapping'] == null, 'FORMAT', 'runtime', '脚本路线不能夹带声明式字段映射');
    } else {
      _check(
        data['list_script'] == null && data['detail_script'] == null,
        'FORMAT',
        'runtime',
        '声明式路线不能夹带脚本',
      );
      mapping = _object(data['mapping'], 'mapping');
      const supportedFields = {
        'id',
        'revision',
        'kind',
        'channel',
        'title',
        'publisher',
        'published_at',
        'updated_at',
        'url',
        'ai_assisted',
        'summary',
        'byline',
        'author_id',
        'tags',
      };
      for (final entry in mapping.entries) {
        _check(
          supportedFields.contains(entry.key),
          'FORMAT',
          'mapping.${entry.key}',
          '映射目标字段不受支持',
        );
        _path(_text(mapping, entry.key, limit: 256), 'mapping.${entry.key}');
      }
      for (final field in const ['id', 'title', 'url', 'published_at']) {
        _text(mapping, field, limit: 256);
      }
    }
    _check(
      manifest.capabilities.contains('detail') ==
          (detail != null && (!manifest.scripted || detailScript != null)),
      'FORMAT',
      'capabilities',
      'detail 能力与实现不一致',
    );
    return SourceDefinition._(
      manifest: manifest,
      list: list,
      detail: detail,
      listScript: listScript,
      detailScript: detailScript,
      mapping: mapping,
      bytes: Uint8List.fromList(bytes),
    );
  }

  factory SourceDefinition.fromJson(Json data) =>
      SourceDefinition.parse(_bytes(jsonEncode(data)));

  final SourceManifest manifest;
  final Json? list;
  final Json? detail;
  final String? listScript;
  final String? detailScript;
  final Json mapping;
  final Uint8List bytes;
  final String digest;

  String get id => manifest.id;
  SourceVersion get version => manifest.version;

  Set<String> addedDomains(SourceDefinition previous) =>
      manifest.domains.difference(previous.manifest.domains);

  bool get hasDetail => manifest.capabilities.contains('detail');
}

void _endpoint(Json request, String field, {required bool mappingRequired}) {
  _template(_text(request, 'path', limit: 2048), '$field.path');
  if (mappingRequired) {
    _path(_text(request, 'items', limit: 256), '$field.items');
    if (request['next'] != null) {
      _path(_text(request, 'next', limit: 256), '$field.next');
    }
  }
}

void _template(String value, String field) {
  final uri = Uri.tryParse(value.replaceAll(RegExp(r'\{[a-z_]+\}'), 'x'));
  _check(
    uri != null &&
        !uri.hasScheme &&
        !uri.hasAuthority &&
        !value.startsWith('//') &&
        !value.contains(r'\'),
    'FORMAT',
    field,
    '请求路径须为相对路径或 HTTPS origin 模板',
  );
  final tokens = RegExp(
    r'\{([a-z_]+)\}',
  ).allMatches(value).map((match) => match[1]!).toSet();
  _check(
    tokens.difference(const {'page', 'cursor', 'id'}).isEmpty,
    'FORMAT',
    field,
    '请求模板包含未知变量',
  );
}

void _path(String value, String field) {
  _check(
    value.isNotEmpty &&
        value.length <= 256 &&
        RegExp(
          r'^[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+|\[[0-9]+\])*$',
        ).hasMatch(value),
    'FORMAT',
    field,
    '数据路径只允许字段名与数组下标',
  );
}

String _origin(String value, String field) {
  final uri = _https(value, field);
  _check(
    uri.path.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        uri.host.toLowerCase() != 'localhost',
    'DOMAIN',
    field,
    '授权域名须为不含路径的 HTTPS origin',
  );
  return uri.origin.toLowerCase();
}

final class SourceStory {
  SourceStory._({
    required this.space,
    required this.card,
    required this.detail,
  });

  factory SourceStory.fromCard(
    String space,
    Json card, [
    Json detail = const {},
  ]) {
    final id = _sourceIdentifier(_text(card, 'id', limit: 128), 'items.id');
    final revision = card['revision'] ?? 1;
    _check(
      revision is int && revision > 0,
      'FORMAT',
      'items.revision',
      '修订须为正整数',
    );
    final kind = card['kind'] ?? 'original';
    _check(cardKinds.contains(kind), 'FORMAT', 'items.kind', '文章类型不受支持');
    _text(card, 'title', limit: 1000);
    _text(card, 'url', limit: 8192);
    _https(_text(card, 'url', limit: 8192), 'items.url');
    final published = _cardTime(card, 'published_at');
    final updated = card['updated_at'] == null
        ? published
        : _cardTime(card, 'updated_at');
    final normalized = <String, dynamic>{
      'id': id,
      'revision': revision,
      'kind': kind,
      'channel': card.str('channel').isEmpty ? 'source' : card.str('channel'),
      'title': card['title'],
      'publisher': card.str('publisher').isEmpty
          ? '第三方来源'
          : card.str('publisher'),
      'published_at': published.toIso8601String(),
      'updated_at': updated.toIso8601String(),
      'url': card['url'],
      'ai_assisted': card['ai_assisted'] == true,
      if (card['summary'] is String) 'summary': card['summary'],
      if (card['byline'] is String) 'byline': card['byline'],
      if (card['author_id'] is String) 'author_id': card['author_id'],
      if (card['tags'] is List) 'tags': card['tags'],
      'allow_offline': true,
    };
    if (kind == 'original' || kind == 'opinion') {
      _sourceIdentifier(
        _text(normalized, 'author_id', limit: 128),
        'items.author_id',
      );
      _text(normalized, 'byline', limit: 500);
    }
    _check(kind != 'brief', 'FORMAT', 'items.kind', '第三方源请使用 original 并附原始链接');
    return SourceStory._(
      space: space,
      card: Map.unmodifiable(normalized),
      detail: Map.unmodifiable(Map<String, dynamic>.from(detail)),
    );
  }

  final String space;
  final Json card;
  final Json detail;

  String get id => card.str('id');
  String get key => '$space:$id';
  String get title => card.str('title');
  String get url => card.str('url');
  bool get hasDetail => detail.containsKey('blocks');

  Story toStory() => Story(space, card, detail);

  Json toJson() => {'space': space, 'card': card, 'detail': detail};
}

final class SourcePage {
  SourcePage._(this.stories, this.nextCursor);

  static const maxCursorLength = 1024;
  static bool validCursor(Object? value) =>
      value is String &&
      value.length <= maxCursorLength &&
      value.trim().isNotEmpty;

  final List<SourceStory> stories;
  final String? nextCursor;

  Json toJson() => {
    'items': [for (final story in stories) story.toJson()],
    'next': nextCursor,
  };
}

Uri _https(String value, String field) {
  try {
    return requireWeb(value);
  } on FormatException {
    return _fail('FORMAT', field, '需要不含凭据的有效 HTTPS 地址');
  }
}

String _sourceIdentifier(String value, String field) {
  try {
    return identifier(value);
  } on FormatException {
    return _fail('IDENTITY', field, '标识只允许字母、数字、短横线和下划线');
  }
}

DateTime _cardTime(Json card, String field) {
  final raw = _text(card, field, limit: 64);
  final value = parseTime(raw);
  _check(value != null, 'FORMAT', 'items.$field', '日期或时区无效');
  return value!;
}
