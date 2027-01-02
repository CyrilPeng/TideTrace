part of 'source_sdk.dart';

final class InstalledSource {
  InstalledSource._({
    required this.repositoryId,
    required this.definition,
    required this.grantedDomains,
    required this.previous,
    this.enabled = true,
  });

  final String repositoryId;
  final SourceDefinition definition;
  final Set<String> grantedDomains;
  final SourceDefinition? previous;
  final bool enabled;

  String get key => '$repositoryId:${definition.id}';
  String get space => 'source-${stableId(key)}';

  InstalledSource _copy({
    SourceDefinition? definition,
    Set<String>? grantedDomains,
    SourceDefinition? previous,
    bool? enabled,
  }) => InstalledSource._(
    repositoryId: repositoryId,
    definition: definition ?? this.definition,
    grantedDomains: grantedDomains ?? this.grantedDomains,
    previous: previous ?? this.previous,
    enabled: enabled ?? this.enabled,
  );
}

final class SourceInstallPlan {
  SourceInstallPlan._({
    required this.repository,
    required this.definition,
    required this.current,
    required this.epoch,
  });

  final SourceRepository repository;
  final SourceDefinition definition;
  final InstalledSource? current;
  final Object epoch;

  Set<String> get addedDomains => current == null
      ? definition.manifest.domains
      : definition.addedDomains(current!.definition);
  bool get runtimeChanged =>
      current != null &&
      current!.definition.manifest.runtime != definition.manifest.runtime;
  bool get runtimeEscalation =>
      current?.definition.manifest.runtime == 'json' &&
      definition.manifest.scripted;
}

final class SourceHost {
  SourceHost({required String hostVersion, this.sdkVersion = 1, Json? state})
    : hostVersion = SourceVersion.parse(hostVersion) {
    _check(sdkVersion > 0, 'COMPATIBILITY', 'sdkVersion', 'SDK 版本须为正整数');
    if (state != null) _restore(state);
  }

  final SourceVersion hostVersion;
  final int sdkVersion;
  final _repositories = <String, SourceRepository>{};
  final _installed = <String, InstalledSource>{};
  Object _epoch = Object();

  List<SourceRepository> get repositories =>
      List.unmodifiable(_repositories.values);
  List<InstalledSource> get installed => List.unmodifiable(_installed.values);

  String? incompatibility(SourceDefinition definition) {
    final manifest = definition.manifest;
    if (manifest.sdkVersion != sdkVersion) {
      return '需要 Source SDK ${manifest.sdkVersion}';
    }
    if (hostVersion.compareTo(manifest.minHostVersion) < 0 ||
        (manifest.maxHostVersion != null &&
            hostVersion.compareTo(manifest.maxHostVersion!) >= 0)) {
      return '需要宿主版本 ≥ ${manifest.minHostVersion}${manifest.maxHostVersion == null ? '' : ' 且 < ${manifest.maxHostVersion}'}';
    }
    return null;
  }

  Future<SourceRepository> addRepository(
    Uri index,
    SourceRepositoryClient client, {
    SourceCancellation? cancel,
    bool Function(SourceRepository)? acceptsIdentity,
  }) async {
    final epoch = _epoch;
    final next = await client.fetch(index, cancel: cancel);
    _check(identical(epoch, _epoch), 'STALE', 'repository', '仓库状态已变化，请重试');
    final byId = _repositories[next.id];
    _check(
      (byId == null || byId.index == next.index) &&
          (acceptsIdentity?.call(next) ?? true),
      'IDENTITY',
      'repository_id',
      '仓库标识已绑定其他地址',
    );
    for (final repository in _repositories.values) {
      _check(
        repository.id == next.id || repository.index != next.index,
        'IDENTITY',
        'repository_id',
        '同一仓库地址不能更改标识',
      );
    }
    for (final item in _installed.values.where(
      (item) => item.repositoryId == next.id,
    )) {
      _requireRelease(next, item.definition, 'installed');
      if (item.previous != null) {
        _requireRelease(next, item.previous!, 'installed.previous');
      }
    }
    _repositories[next.id] = next;
    _epoch = Object();
    return next;
  }

  void removeRepository(String repositoryId) {
    _repositories.remove(repositoryId);
    _installed.removeWhere((key, item) => item.repositoryId == repositoryId);
    _epoch = Object();
  }

  Future<SourceInstallPlan> prepareInstall(
    String repositoryId,
    String sourceId,
    String version,
    SourceRepositoryClient client, {
    SourceCancellation? cancel,
  }) async {
    final repository =
        _repositories[repositoryId] ??
        _fail('NOT_FOUND', 'repository', '请先添加来源仓库');
    final definition = await client.definition(
      repository,
      sourceId,
      version,
      cancel: cancel,
    );
    final reason = incompatibility(definition);
    _check(reason == null, 'COMPATIBILITY', 'manifest', reason ?? '版本不兼容');
    for (final (field, script) in [
      ('list_script', definition.listScript),
      ('detail_script', definition.detailScript),
    ]) {
      if (script == null) continue;
      cancel?.throwIfCancelled();
      final runtime = client.limits._runtimeFor(script, field);
      await _guardScript(
        runtime.startValidation(script),
        client.limits.scriptTimeout,
        cancel,
        field: field,
      );
    }
    cancel?.throwIfCancelled();
    final key = '$repositoryId:$sourceId';
    final current = _installed[key];
    if (current != null) {
      _check(
        definition.version.compareTo(current.definition.version) > 0,
        'VERSION',
        'version',
        '正式更新必须选择更高版本',
      );
    }
    return SourceInstallPlan._(
      repository: repository,
      definition: definition,
      current: current,
      epoch: _epoch,
    );
  }

  InstalledSource confirmInstall(
    SourceInstallPlan plan, {
    required bool confirmed,
    Set<String> grantedDomains = const {},
    bool allowRuntimeChange = false,
  }) {
    _check(confirmed, 'CONSENT', 'confirmed', '请确认安装来源及权限');
    _check(
      identical(plan.epoch, _epoch) &&
          identical(_repositories[plan.repository.id], plan.repository),
      'STALE',
      'plan',
      '仓库或安装状态已变化，请重新核对',
    );
    final reason = incompatibility(plan.definition);
    _check(reason == null, 'COMPATIBILITY', 'manifest', reason ?? '版本不兼容');
    _check(
      _sameStrings(grantedDomains, plan.addedDomains),
      'CONSENT',
      'domains',
      '请逐项确认全部新增域名',
    );
    _check(
      !plan.runtimeEscalation || allowRuntimeChange,
      'CONSENT',
      'runtime',
      '声明式来源升级为脚本须单独确认',
    );
    final current = plan.current;
    final retained =
        current?.grantedDomains.intersection(
          plan.definition.manifest.domains,
        ) ??
        <String>{};
    final item = InstalledSource._(
      repositoryId: plan.repository.id,
      definition: plan.definition,
      grantedDomains: Set.unmodifiable({...retained, ...grantedDomains}),
      previous: current?.definition,
    );
    _installed[item.key] = item;
    _epoch = Object();
    return item;
  }

  InstalledSource? previousVersion(String repositoryId, String sourceId) {
    final current = _installed['$repositoryId:$sourceId'];
    final previous = current?.previous;
    if (current == null ||
        previous == null ||
        incompatibility(previous) != null ||
        !_releaseAvailable(
          _repositories[current.repositoryId]!,
          current.definition,
        ) ||
        !_releaseAvailable(_repositories[current.repositoryId]!, previous)) {
      return null;
    }
    return InstalledSource._(
      repositoryId: current.repositoryId,
      definition: previous,
      grantedDomains: Set.unmodifiable(
        current.grantedDomains.intersection(previous.manifest.domains),
      ),
      previous: null,
    );
  }

  void disable(String repositoryId, String sourceId) {
    final key = '$repositoryId:$sourceId';
    final item = _installed[key] ?? _fail('NOT_FOUND', 'source', '来源尚未安装');
    _installed[key] = item._copy(enabled: false);
    _epoch = Object();
  }

  void enable(String repositoryId, String sourceId) {
    final key = '$repositoryId:$sourceId';
    final item = _installed[key] ?? _fail('NOT_FOUND', 'source', '来源尚未安装');
    final reason = incompatibility(item.definition);
    _check(reason == null, 'COMPATIBILITY', 'manifest', reason ?? '版本不兼容');
    _requireRelease(
      _repositories[item.repositoryId]!,
      item.definition,
      'version',
    );
    _installed[key] = item._copy(enabled: true);
    _epoch = Object();
  }

  Json toJson() => {
    'schema_version': 1,
    'repositories': [
      for (final repository in _repositories.values)
        {
          'index': repository.index.toString(),
          'digest': repository.digest,
          'bytes': base64Encode(repository.bytes),
        },
    ],
    'installed': [
      for (final item in _installed.values)
        {
          'repository_id': item.repositoryId,
          'digest': item.definition.digest,
          'definition': base64Encode(item.definition.bytes),
          'grants': item.grantedDomains.toList()..sort(),
          'enabled': item.enabled,
          if (item.previous != null)
            'previous': {
              'digest': item.previous!.digest,
              'definition': base64Encode(item.previous!.bytes),
            },
        },
    ],
  };

  void _restore(Json state) {
    _fields(state, 'state', {'schema_version', 'repositories', 'installed'});
    _check(
      state['schema_version'] == 1,
      'STATE',
      'schema_version',
      '来源状态版本不受支持',
    );
    const limits = SourceLimits();
    for (final raw in _array(state['repositories'], 'repositories')) {
      final record = _fields(_object(raw, 'repositories'), 'repositories', {
        'index',
        'digest',
        'bytes',
      });
      final bytes = _stateBytes(
        record['bytes'],
        limits.maxRepositoryBytes,
        'repositories.bytes',
      );
      _check(
        _digest(bytes) == _text(record, 'digest', limit: 64),
        'DIGEST',
        'repositories.digest',
        '仓库状态摘要无效',
      );
      final repository = SourceRepository.parse(
        bytes,
        _https(_text(record, 'index', limit: 8192), 'repositories.index'),
      );
      _check(
        !_repositories.containsKey(repository.id) &&
            !_repositories.values.any((item) => item.index == repository.index),
        'IDENTITY',
        'repositories',
        '仓库状态包含重复标识或地址',
      );
      _repositories[repository.id] = repository;
    }
    for (final raw in _array(state['installed'], 'installed')) {
      final record = _fields(
        _object(raw, 'installed'),
        'installed',
        {'repository_id', 'digest', 'definition', 'grants', 'enabled'},
        optional: {'previous'},
      );
      final repository =
          _repositories[_text(record, 'repository_id', limit: 128)] ??
          _fail('IDENTITY', 'installed.repository_id', '安装记录没有绑定的仓库');
      final definition = _restoreDefinition(
        record,
        limits.maxDefinitionBytes,
        'installed',
      );
      var available = _releaseAvailable(repository, definition);
      final release = _releaseFor(repository, definition);
      if (release != null) _requireRelease(repository, definition, 'installed');
      final reason = incompatibility(definition);
      _check(reason == null, 'COMPATIBILITY', 'installed', reason ?? '来源不兼容');
      final grants = <String>{};
      for (final rawGrant in _array(record['grants'], 'installed.grants')) {
        _check(rawGrant is String, 'FORMAT', 'installed.grants', '授权域名无效');
        _check(
          grants.add(_origin(rawGrant as String, 'installed.grants')),
          'CONSENT',
          'installed.grants',
          '授权域名不能重复',
        );
      }
      _check(
        _sameStrings(grants, definition.manifest.domains),
        'CONSENT',
        'installed.grants',
        '恢复授权必须与原定义逐项一致',
      );
      _check(
        record['enabled'] is bool,
        'FORMAT',
        'installed.enabled',
        '启用状态无效',
      );
      SourceDefinition? previous;
      if (record['previous'] != null) {
        final saved = _fields(
          _object(record['previous'], 'installed.previous'),
          'installed.previous',
          {'digest', 'definition'},
        );
        previous = _restoreDefinition(
          saved,
          limits.maxDefinitionBytes,
          'installed.previous',
        );
        available = available && _releaseAvailable(repository, previous);
        if (_releaseFor(repository, previous) != null) {
          _requireRelease(repository, previous, 'installed.previous');
        }
        _check(
          previous.id == definition.id &&
              previous.version.compareTo(definition.version) < 0,
          'IDENTITY',
          'installed.previous',
          '上一版身份或版本方向无效',
        );
        _check(
          incompatibility(previous) == null,
          'COMPATIBILITY',
          'installed.previous',
          '上一版与当前宿主不兼容',
        );
      }
      final item = InstalledSource._(
        repositoryId: repository.id,
        definition: definition,
        grantedDomains: Set.unmodifiable(grants),
        previous: previous,
        enabled: record['enabled'] as bool && available,
      );
      _check(
        !_installed.containsKey(item.key),
        'IDENTITY',
        'installed',
        '安装状态包含重复来源',
      );
      _installed[item.key] = item;
    }
    _epoch = Object();
  }

  SourceDefinition _restoreDefinition(
    Json record,
    int maximumBytes,
    String field,
  ) {
    final bytes = _stateBytes(
      record['definition'],
      maximumBytes,
      '$field.definition',
    );
    _check(
      _digest(bytes) == _text(record, 'digest', limit: 64),
      'DIGEST',
      '$field.digest',
      '来源定义状态摘要无效',
    );
    return SourceDefinition.parse(bytes);
  }

  SourceRelease? _releaseFor(
    SourceRepository repository,
    SourceDefinition definition,
  ) => repository.releases['${definition.id}@${definition.version.text}'];

  bool _releaseAvailable(
    SourceRepository repository,
    SourceDefinition definition,
  ) => _releaseFor(repository, definition)?.sha256 == definition.digest;

  SourceRelease _requireRelease(
    SourceRepository repository,
    SourceDefinition definition,
    String field,
  ) {
    final release = _releaseFor(repository, definition);
    _check(release != null, 'NOT_FOUND', field, '仓库必须保留已安装及回退版本');
    _check(
      release!.sha256 == definition.digest,
      'DIGEST',
      field,
      '来源定义与仓库版本摘要不符',
    );
    return release;
  }
}

bool _sameStrings(Set<String> left, Set<String> right) =>
    left.length == right.length && left.containsAll(right);

Json _fields(
  Json data,
  String field,
  Set<String> required, {
  Set<String> optional = const {},
}) {
  _check(
    data.keys.every(
          (key) => required.contains(key) || optional.contains(key),
        ) &&
        required.every(data.containsKey),
    'STATE',
    field,
    '状态字段缺失或包含未知字段',
  );
  return data;
}

Uint8List _stateBytes(Object? value, int maximumBytes, String field) {
  _check(
    value is String && value.length <= ((maximumBytes + 2) ~/ 3) * 4,
    'LIMIT',
    field,
    '状态字节长度无效',
  );
  try {
    final bytes = base64Decode(value as String);
    _check(bytes.length <= maximumBytes, 'LIMIT', field, '状态字节超过大小限制');
    return Uint8List.fromList(bytes);
  } on FormatException {
    return _fail('STATE', field, '状态 Base64 编码无效');
  }
}
