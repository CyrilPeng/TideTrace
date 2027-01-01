part of 'source_sdk.dart';

final class SourceRelease {
  SourceRelease._(this.id, this.version, this.path, this.sha256);

  factory SourceRelease.parse(Object? value) {
    final data = _object(value, 'sources');
    final id = _sourceIdentifier(_text(data, 'id', limit: 128), 'sources.id');
    final version = SourceVersion.parse(_text(data, 'version', limit: 32));
    final path = _text(data, 'path', limit: 2048);
    final uri = Uri.tryParse(path);
    _check(
      uri != null &&
          !uri.hasScheme &&
          !uri.hasAuthority &&
          !uri.hasQuery &&
          !uri.hasFragment &&
          !path.startsWith('/') &&
          !path.contains(r'\') &&
          !path.split('/').contains('..'),
      'FORMAT',
      'sources.path',
      '定义路径须为仓库内相对路径',
    );
    final digest = _text(data, 'sha256', limit: 64).toLowerCase();
    _check(
      RegExp(r'^[0-9a-f]{64}$').hasMatch(digest),
      'FORMAT',
      'sources.sha256',
      '定义摘要须为 SHA-256',
    );
    return SourceRelease._(id, version, path, digest);
  }

  final String id;
  final SourceVersion version;
  final String path;
  final String sha256;
  String get key => '$id@${version.text}';
}

final class SourceRepository {
  factory SourceRepository.fixture() => SourceFixtures.repository();

  SourceRepository._({
    required this.index,
    required this.id,
    required this.name,
    required this.releases,
    required this.bytes,
  }) : digest = _digest(bytes);

  factory SourceRepository.parse(List<int> bytes, Uri index) {
    final normalized = _https(index.toString(), 'repository');
    _check(
      !normalized.hasQuery && !normalized.hasFragment,
      'FORMAT',
      'repository',
      '仓库地址不能包含查询或片段',
    );
    final raw = () {
      try {
        return utf8.decode(bytes, allowMalformed: false);
      } on FormatException {
        return _fail('FORMAT', 'repository', '仓库索引须为有效 UTF-8');
      }
    }();
    final data = _object(_json(raw, 'repository', 16), 'repository');
    _check(
      data['kind'] == 'source' && data['schema_version'] == 1,
      'FORMAT',
      'repository.kind',
      '不是受支持的第三方源仓库',
    );
    final releases = <String, SourceRelease>{};
    for (final rawRelease in _array(data['sources'], 'sources')) {
      final release = SourceRelease.parse(rawRelease);
      _check(
        !releases.containsKey(release.key),
        'FORMAT',
        'sources',
        '仓库包含重复版本',
      );
      releases[release.key] = release;
    }
    return SourceRepository._(
      index: normalized,
      id: _sourceIdentifier(
        _text(data, 'repository_id', limit: 128),
        'repository_id',
      ),
      name: _text(data, 'name', limit: 200),
      releases: Map.unmodifiable(releases),
      bytes: Uint8List.fromList(bytes),
    );
  }

  final Uri index;
  final String id;
  final String name;
  final Map<String, SourceRelease> releases;
  final Uint8List bytes;
  final String digest;

  Iterable<String> get sourceIds =>
      releases.values.map((release) => release.id).toSet();

  SourceRelease release(String sourceId, String version) {
    final key = '$sourceId@$version';
    return releases[key] ?? _fail('NOT_FOUND', 'version', '仓库中没有这个具体来源版本');
  }

  Uri definitionUri(SourceRelease release) {
    final resolved = index.resolveUri(Uri.parse(release.path));
    _check(
      resolved.origin == index.origin,
      'DOMAIN',
      'sources.path',
      '定义必须来自同一仓库 origin',
    );
    return resolved;
  }
}

final class SourceRepositoryClient {
  SourceRepositoryClient(this.transport, {this.limits = const SourceLimits()}) {
    limits.validate();
  }

  final Transport transport;
  final SourceLimits limits;

  Future<SourceRepository> fetch(
    Uri index, {
    SourceCancellation? cancel,
  }) async {
    final token = cancel?.token() ?? CancelToken();
    try {
      final download = await _guard(
        () => transport.fetch(
          index,
          limit: limits.maxRepositoryBytes,
          cancel: token,
        ),
        cancel,
        limits.requestTimeout,
        onTimeout: () => token.cancel('timeout'),
      );
      download.ensureOk();
      _check(
        download.bytes.length <= limits.maxRepositoryBytes,
        'LIMIT',
        'repository',
        '仓库索引超过大小限制',
      );
      cancel?.throwIfCancelled();
      return SourceRepository.parse(download.bytes, index);
    } catch (error) {
      throw _sourceError(error);
    }
  }

  Future<SourceDefinition> definition(
    SourceRepository repository,
    String sourceId,
    String version, {
    SourceCancellation? cancel,
  }) async {
    final release = repository.release(sourceId, version);
    final token = cancel?.token() ?? CancelToken();
    try {
      final download = await _guard(
        () => transport.fetch(
          repository.definitionUri(release),
          limit: limits.maxDefinitionBytes,
          cancel: token,
        ),
        cancel,
        limits.requestTimeout,
        onTimeout: () => token.cancel('timeout'),
      );
      download.ensureOk();
      _check(
        download.bytes.length <= limits.maxDefinitionBytes,
        'LIMIT',
        'definition',
        '来源定义超过大小限制',
      );
      _check(
        _digest(download.bytes) == release.sha256,
        'DIGEST',
        'definition',
        '来源定义与仓库摘要不符',
      );
      final definition = SourceDefinition.parse(
        download.bytes,
        maximumDepth: limits.maxJsonDepth,
      );
      _check(
        definition.id == sourceId && definition.version.text == version,
        'IDENTITY',
        'definition',
        '定义身份或版本与仓库记录不符',
      );
      cancel?.throwIfCancelled();
      return definition;
    } catch (error) {
      throw _sourceError(error);
    }
  }
}
