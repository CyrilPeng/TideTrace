part of 'plugin_sdk.dart';

final class InstalledPlugin {
  InstalledPlugin._(this.project, this.channel, this.reason, this.previous);

  final PluginProject project;
  final String channel;
  final String? reason;
  final PluginProject? previous;
  PluginManifest get manifest => project.manifest;
  bool get local => channel == 'local';
  String get key => _installKey(manifest, channel);
  bool get enabled => reason == null;
  List<String> get grants => enabled ? manifest.permissions : const [];

  Json _save() => {
    'key': key,
    'version': manifest.version,
    'digest': project.digest,
    'source': base64Encode(project.bytes),
    'grants': grants,
    if (previous != null) 'previous': base64Encode(previous!.bytes),
  };
}

String _installKey(PluginManifest manifest, String channel) =>
    '$channel:${manifest.id}';

final class PluginPlan {
  PluginPlan._(
    this.project,
    this.channel,
    this._epoch,
    InstalledPlugin? before,
    this._previous,
    this.review,
  ) : _changes = PluginChanges._(
        [],
        before?.grants ?? [],
        project.manifest.permissions,
      );

  final PluginProject project;
  final String channel;
  final Object _epoch;
  final PluginProject? _previous;
  final MarketReview? review;
  final PluginChanges _changes;
  bool get local => channel == 'local';
  String get key => _installKey(project.manifest, channel);
  List<String> get added => _changes.added;
  List<String> get removed => _changes.removed;
}

final class PluginHost {
  PluginHost({
    required this.platform,
    this.version = '1.0.0',
    this.sdk = 1,
    bool testMarket = false,
    bool productionMarket = false,
    bool developerMode = false,
    Json? state,
  }) : _testMarket = testMarket,
       _productionMarket = productionMarket,
       _developerMode = developerMode,
       _version = _versionOrder(version, 'host') {
    _check(
      PluginManifest.platformsV1.contains(platform),
      'PLATFORM',
      'platform',
      '未知平台',
    );
    _check(sdk > 0, 'SDK', 'sdk', 'SDK 版本须为正整数');
    if (state != null && state.isNotEmpty) _restore(state);
  }

  final String platform;
  final String version;
  final int sdk;
  final int _version;
  bool _testMarket;
  final bool _productionMarket;
  bool _developerMode;
  final _available = <String, bool>{'test': false, 'production': false};
  final _indexes = <String, _MarketIndex>{};
  final _marketEpoch = <String, Object>{
    'test': Object(),
    'production': Object(),
  };
  Object _epoch = Object();
  final _installed = <String, InstalledPlugin>{};

  bool get available => availableFor('test');
  bool availableFor(String channel) => _available[channel] ?? false;
  int get revision => revisionFor('test');
  int revisionFor(String channel) => _indexes[channel]?.revision ?? 0;
  bool get testMarket => _testMarket;
  bool get productionMarket => _productionMarket;
  bool get developerMode => _developerMode;
  List<MarketEntry> get entries => entriesFor('test');
  List<MarketEntry> entriesFor(String channel) => List.unmodifiable(
    _indexes[channel]?.records.values ?? const <MarketEntry>[],
  );
  List<InstalledPlugin> get installed => List.unmodifiable(_installed.values);

  set testMarket(bool value) {
    if (_testMarket == value) return;
    _testMarket = value;
    offline(channel: 'test');
    _recheck();
  }

  set developerMode(bool value) {
    if (_developerMode == value) return;
    _developerMode = value;
    _epoch = Object();
    _recheck();
  }

  String? incompatibility(PluginManifest manifest) {
    if (manifest.sdkVersion != sdk) {
      return '需要 Plugin SDK ${manifest.sdkVersion}';
    }
    if (!manifest.platforms.contains(platform)) return '此版本不支持 $platform';
    if (_version < _versionOrder(manifest.minHostVersion) ||
        _version >= _versionOrder(manifest.maxHostVersion)) {
      return '需要宿主版本 ≥ ${manifest.minHostVersion} 且 < ${manifest.maxHostVersion}';
    }
    return null;
  }

  void _compatible(PluginManifest manifest) {
    final reason = incompatibility(manifest);
    if (reason != null) throw PluginProblem('INCOMPATIBLE', 'manifest', reason);
  }

  void _requireTest() => _check(testMarket, 'CHANNEL', 'channel', '请先明确开启测试频道');

  void _requireChannel(String channel) {
    if (channel == 'test') {
      _requireTest();
    } else if (channel == 'production') {
      _check(productionMarket, 'CHANNEL', 'channel', '此构建未配置固定的官方生产市场');
    } else {
      throw const PluginProblem('CHANNEL', 'channel', '未知市场频道');
    }
  }

  void _requireDeveloper() =>
      _check(developerMode, 'DEVELOPER', 'developerMode', '请先开启开发者模式');

  void offline({String? channel}) {
    for (final name in channel == null ? _available.keys : [channel]) {
      _check(_available.containsKey(name), 'CHANNEL', 'channel', '未知市场频道');
      _available[name] = false;
      _marketEpoch[name] = Object();
    }
    _epoch = Object();
  }

  void refresh(List<int> bytes, {String channel = 'test'}) {
    _requireChannel(channel);
    offline(channel: channel);
    final next = _MarketIndex.parse(bytes, channel);
    next.reconcile(_indexes[channel]);
    _indexes[channel] = next;
    _recheck();
    _available[channel] = true;
  }

  void _recheck() {
    _installed.updateAll((key, item) {
      final record = _indexes[item.channel]?.records[item.manifest._key];
      String? reason;
      if (item.local && !developerMode) {
        reason = '开发者模式已关闭';
      } else if (!item.local && record?.withdrawn == true) {
        reason = record!.reason;
      } else if (item.channel == 'test' && !testMarket) {
        reason = '测试频道已关闭';
      } else if (item.channel == 'production' && !productionMarket) {
        reason = '此构建未启用正式市场';
      } else {
        reason = incompatibility(item.manifest);
      }
      if (reason == null && !item.enabled) reason = '已停用，请重新确认权限';
      return InstalledPlugin._(
        item.project,
        item.channel,
        reason,
        item.previous,
      );
    });
  }

  List<MarketEntry> listingsFor(String channel) {
    final selected = <String, MarketEntry>{};
    bool eligible(MarketEntry entry) =>
        !entry.withdrawn && incompatibility(entry.manifest) == null;
    for (final entry in entriesFor(channel)) {
      final id = entry.manifest.id;
      final previous = selected[id];
      if (previous == null ||
          (eligible(entry) != eligible(previous)
              ? eligible(entry)
              : _versionOrder(entry.manifest.version) >
                    _versionOrder(previous.manifest.version))) {
        selected[id] = entry;
      }
    }
    return selected.values.toList();
  }

  List<MarketEntry> candidates(
    String id, {
    bool rollback = false,
    String channel = 'test',
  }) {
    _requireChannel(channel);
    _check(availableFor(channel), 'OFFLINE', 'index', '索引不可用，暂停安装和更新');
    final installed = _installed['$channel:$id'];
    final current = installed == null
        ? null
        : _versionOrder(installed.manifest.version);
    final result = _indexes[channel]!.records.values.where((entry) {
      final manifest = entry.manifest;
      if (manifest.id != id ||
          entry.withdrawn ||
          incompatibility(manifest) != null) {
        return false;
      }
      if (current == null) return !rollback;
      final target = _versionOrder(manifest.version);
      return rollback ? target < current : target > current;
    }).toList();
    result.sort(
      (left, right) => _versionOrder(
        right.manifest.version,
      ).compareTo(_versionOrder(left.manifest.version)),
    );
    return result;
  }

  void _checkCandidate(MarketEntry entry, bool rollback) {
    _requireChannel(entry.channel);
    _check(!entry.withdrawn, 'WITHDRAWN', 'status', '该版本已撤回');
    _compatible(entry.manifest);
    _check(
      candidates(
        entry.manifest.id,
        rollback: rollback,
        channel: entry.channel,
      ).contains(entry),
      'UNAVAILABLE',
      'version',
      '请重新选择本索引中方向正确的已批准版本',
    );
  }

  PluginPlan prepareMarket(
    MarketEntry entry,
    List<int> bytes, {
    bool rollback = false,
  }) {
    _checkCandidate(entry, rollback);
    final project = entry._verify(bytes);
    return PluginPlan._(
      project,
      entry.channel,
      _epoch,
      _installed[_installKey(project.manifest, entry.channel)],
      null,
      entry.review,
    );
  }

  PluginPlan prepareLocal(PluginProject project) {
    _requireDeveloper();
    _compatible(project.manifest);
    final existing = _installed[_installKey(project.manifest, 'local')];
    final previous = existing?.project.digest == project.digest
        ? existing?.previous
        : existing?.project;
    return PluginPlan._(project, 'local', _epoch, existing, previous, null);
  }

  Future<PluginPlan> loadLocal(String path) async {
    _requireDeveloper();
    return prepareLocal(await PluginProject.read(path));
  }

  PluginPlan importZip(List<int> bytes) {
    _requireDeveloper();
    return prepareLocal(PluginProject.fromZip(bytes));
  }

  PluginPlan prepareLocalRollback(String key) {
    _requireDeveloper();
    final previous = _item(key).previous;
    if (previous == null) {
      throw const PluginProblem('UNAVAILABLE', 'version', '没有可回退的本地版本');
    }
    return prepareLocal(previous);
  }

  PluginPlan prepareEnable(String key) {
    final item = _item(key);
    _compatible(item.manifest);
    if (item.local) {
      _requireDeveloper();
    } else {
      _requireChannel(item.channel);
      final entry = _indexes[item.channel]?.records[item.manifest._key];
      _check(entry != null, 'OFFLINE', 'index', '缺少对应的市场记录');
      entry!._verify(item.project.bytes);
    }
    return PluginPlan._(
      item.project,
      item.channel,
      _epoch,
      item,
      item.previous,
      _indexes[item.channel]?.records[item.manifest._key]?.review,
    );
  }

  InstalledPlugin install(
    PluginPlan plan, {
    required bool confirmed,
    required Iterable<String> allow,
  }) {
    final granted = _samePermissions(allow, plan.added);
    _check(confirmed && granted, 'CONSENT', 'permissions', '请确认本次操作及全部新增权限');
    _check(plan._epoch == _epoch, 'STALE', 'plan', '安装状态已变化，请重新核对版本和权限');
    final item = InstalledPlugin._(
      plan.project,
      plan.channel,
      null,
      plan._previous,
    );
    _installed[item.key] = item;
    _epoch = Object();
    return item;
  }

  InstalledPlugin _item(String key) =>
      _installed[key] ??
      (throw const PluginProblem('UNAVAILABLE', 'key', '请先安装插件'));

  void disable(String key) {
    final item = _item(key);
    if (item.enabled) {
      _installed[key] = InstalledPlugin._(
        item.project,
        item.channel,
        '已停用',
        item.previous,
      );
    }
    _epoch = Object();
  }

  void remove(String key) {
    _installed.remove(key);
    _epoch = Object();
  }

  PluginProject _active(String key) {
    final item = _item(key);
    _check(item.enabled, 'DISABLED', 'key', '该插件已停用');
    return item.project;
  }

  bool canShare(String key) {
    final item = _installed[key];
    return item != null && item.enabled && item.manifest.kind == 'share';
  }

  String share(
    String key, {
    required String title,
    required String url,
    String? author,
  }) => _active(key)._render(title: title, url: url, author: author);

  Json theme(String key) =>
      _active(key).theme ??
      (throw const PluginProblem('KIND', 'theme', '请选择主题插件'));

  Json toJson() => {
    'schemaVersion': 1,
    if (_indexes['test'] != null)
      'index': base64Encode(_indexes['test']!.bytes),
    if (_indexes['production'] != null)
      'productionIndex': base64Encode(_indexes['production']!.bytes),
    'installed': [for (final item in _installed.values) item._save()],
  };

  void _restore(Json state) {
    _fields(
      state,
      'state',
      {'schemaVersion', 'installed'},
      {'index', 'productionIndex'},
    );
    _integer(state['schemaVersion'], 'schemaVersion');
    if (state.containsKey('index')) {
      _indexes['test'] = _MarketIndex.parse(
        _savedBytes(state['index'], _indexLimit),
      );
    }
    if (state.containsKey('productionIndex')) {
      _indexes['production'] = _MarketIndex.parse(
        _savedBytes(state['productionIndex'], _indexLimit),
        'production',
      );
    }
    final items = state['installed'];
    if (items is! List) {
      throw const PluginProblem('STATE', 'installed', '安装记录须为列表');
    }
    final seen = <String>{};
    for (final raw in items) {
      final InstalledPlugin item;
      try {
        item = _restoreItem(raw);
      } on PluginProblem {
        continue;
      }
      if (seen.add(item.key)) {
        _installed[item.key] = item;
      } else {
        _installed.remove(item.key);
      }
    }
    _recheck();
  }

  InstalledPlugin _restoreItem(Object? raw) {
    final record = _fields(
      raw,
      'installed',
      {'key', 'version', 'digest', 'source', 'grants'},
      {'previous'},
    );
    final key = record.str('key');
    final separator = key.indexOf(':');
    _check(separator > 0, 'STATE', 'key', '安装身份缺少频道');
    final channel = key.substring(0, separator);
    _check(
      channel == 'local' || channel == 'test' || channel == 'production',
      'STATE',
      'key',
      '未知安装频道',
    );
    final local = channel == 'local';
    final bytes = _savedBytes(record['source'], _artifactLimit);
    final PluginProject project;
    if (local) {
      project = PluginProject.parse(bytes);
    } else {
      final entry = _indexes[channel]
          ?.records['${key.substring(separator + 1)}@${record.str('version')}'];
      if (entry == null) {
        throw const PluginProblem('STATE', 'index', '缺少对应的市场记录');
      }
      project = entry._verify(bytes, restoring: true);
    }
    _check(
      key == _installKey(project.manifest, channel) &&
          project.digest == record['digest'] &&
          project.manifest.version == record['version'],
      'STATE',
      'installed',
      '安装身份、版本或摘要与制品不符',
    );
    PluginProject? previous;
    if (record.containsKey('previous')) {
      previous = PluginProject.parse(
        _savedBytes(record['previous'], _artifactLimit),
      );
      _check(
        local && previous.manifest.id == project.manifest.id,
        'STATE',
        'previous',
        '本地历史身份不符',
      );
    }
    final enabled = _equality.equals(
      record['grants'],
      project.manifest.permissions,
    );
    return InstalledPlugin._(
      project,
      channel,
      enabled ? null : '已停用',
      previous,
    );
  }
}

Uint8List _savedBytes(Object? encoded, int limit) {
  if (encoded is String && encoded.length <= ((limit + 2) ~/ 3) * 4) {
    try {
      return base64Decode(encoded);
    } on FormatException {
      throw const PluginProblem('STATE', 'source', '保存的制品编码无效');
    }
  }
  throw const PluginProblem('STATE', 'source', '保存的制品长度无效');
}
