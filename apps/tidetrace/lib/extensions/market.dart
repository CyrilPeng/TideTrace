part of 'plugin_sdk.dart';

final _digestPattern = RegExp(r'^[0-9a-f]{64}$');

final class MarketEntry {
  MarketEntry._(
    this.manifest,
    this.status,
    this.reason,
    this.artifact,
    this.sha256,
    this.size,
  );

  factory MarketEntry._parse(Object? value, int position) {
    final field = 'plugins[$position]';
    final json = _fields(
      value,
      field,
      {'manifest', 'status', 'reason', 'sha256', 'size'},
      {'artifact'},
    );
    final manifest = PluginManifest._parse(json['manifest']);
    final status = json.str('status');
    _check(
      status == 'approved' || status == 'withdrawn',
      'STATUS',
      field,
      '仅接受获准或撤回记录',
    );
    final reason = _label(json['reason'], '$field.reason', 300);
    final size = _integer(json['size'], '$field.size', max: _artifactLimit);
    final digest = json.str('sha256');
    _check(
      _digestPattern.hasMatch(digest),
      'DIGEST',
      '$field.sha256',
      '需要小写十六进制 SHA-256',
    );
    final expected = 'artifacts/${manifest.id}/${manifest.version}.json';
    if (status == 'approved') {
      _check(
        json['artifact'] == expected,
        'PATH',
        '$field.artifact',
        '制品路径与批准版本不符',
      );
    } else {
      _check(
        !json.containsKey('artifact'),
        'PATH',
        '$field.artifact',
        '撤回条目禁止携带制品路径',
      );
    }
    return MarketEntry._(
      manifest,
      status,
      reason,
      status == 'approved' ? expected : null,
      digest,
      size,
    );
  }

  final PluginManifest manifest;
  final String status;
  final String reason;
  final String? artifact;
  final String sha256;
  final int size;
  bool get withdrawn => status == 'withdrawn';

  PluginProject _verify(List<int> source, {bool restoring = false}) {
    _check(restoring || !withdrawn, 'WITHDRAWN', 'status', '该版本已撤回');
    _check(source.length == size, 'DIGEST', 'size', '制品长度与审核记录不符');
    final bytes = _copyBytes(source, _artifactLimit);
    _check(
      crypto.sha256.convert(bytes).toString() == sha256,
      'DIGEST',
      'sha256',
      '制品摘要与审核记录不符',
    );
    final project = PluginProject.parse(bytes);
    _check(
      _equality.equals(manifest._data, project.manifest._data),
      'SWAP',
      'manifest',
      '制品清单与审核记录不符',
    );
    return project;
  }

  bool _sameArtifact(MarketEntry other) =>
      size == other.size &&
      sha256 == other.sha256 &&
      _equality.equals(manifest._data, other.manifest._data);
}

final class _MarketIndex {
  _MarketIndex._(this.bytes, this.revision, this.records);

  factory _MarketIndex.parse(List<int> source) {
    final bytes = _copyBytes(source, _indexLimit);
    final data = _fields(_decode(bytes, limit: _indexLimit), 'index', {
      'schemaVersion',
      'channel',
      'revision',
      'plugins',
    });
    _integer(data['schemaVersion'], 'schemaVersion');
    _check(data['channel'] == 'test', 'CHANNEL', 'channel', '仅支持测试频道');
    final revision = _integer(
      data['revision'],
      'revision',
      max: 9007199254740991,
    );
    final items = data['plugins'];
    if (items is! List) {
      throw const PluginProblem('SHAPE', 'plugins', '版本列表须为数组');
    }
    final records = <String, MarketEntry>{};
    final kinds = <String, String>{};
    for (final (position, item) in items.indexed) {
      final record = MarketEntry._parse(item, position);
      final manifest = record.manifest;
      final kind = kinds.putIfAbsent(manifest.id, () => manifest.kind);
      _check(
        kind == manifest.kind,
        'KIND',
        'plugins[$position]',
        '同一 ID 不可改变插件类型',
      );
      _check(
        !records.containsKey(manifest._key),
        'DUPLICATE',
        'plugins[$position]',
        '存在重复版本',
      );
      records[manifest._key] = record;
    }
    return _MarketIndex._(bytes, revision, records);
  }

  final Uint8List bytes;
  final int revision;
  final Map<String, MarketEntry> records;

  void reconcile(_MarketIndex? previous) {
    if (previous == null) return;
    _check(revision >= previous.revision, 'STALE', 'revision', '索引修订倒退');
    final same = revision == previous.revision;
    _check(
      !same || records.length == previous.records.length,
      'STALE',
      'revision',
      '同一修订内容发生变化',
    );
    for (final entry in previous.records.values) {
      final current = records[entry.manifest._key];
      if (current == null) {
        throw const PluginProblem('MISSING', 'plugins', '索引遗漏历史版本');
      }
      final matches = entry._sameArtifact(current);
      final unchanged =
          matches &&
          entry.status == current.status &&
          entry.reason == current.reason;
      _check(!same || unchanged, 'STALE', 'revision', '同一修订内容发生变化');
      _check(matches, 'SWAP', 'plugins', '同一版本的清单或制品发生变化');
      _check(
        !entry.withdrawn || unchanged,
        'WITHDRAWN',
        'plugins',
        '撤回记录不可修改或恢复',
      );
    }
  }
}

final class PluginMarket {
  PluginMarket(this.transport, Uri origin) : origin = _origin(origin);

  final Transport transport;
  final Uri origin;

  static Uri _origin(Uri origin) {
    final safe = webUri(origin.toString(), local: true);
    if (safe == null ||
        safe.hasQuery ||
        safe.hasFragment ||
        !{'', '/'}.contains(safe.path)) {
      throw const PluginProblem('URL', 'market', '请使用可信的 HTTPS 市场域名或环回调试地址');
    }
    return safe.replace(path: '/');
  }

  String? linkedId(Uri link) {
    if (!link.hasAuthority ||
        !{'http', 'https'}.contains(link.scheme) ||
        link.userInfo.isNotEmpty ||
        link.origin != origin.origin ||
        !{'', '/'}.contains(link.path) ||
        link.hasFragment ||
        link.queryParametersAll.length != 1) {
      return null;
    }
    final id = link.queryParametersAll['id']?.singleOrNull;
    if (id == null ||
        id.length > 80 ||
        !_idPattern.hasMatch(id) ||
        _reservedId.hasMatch(id)) {
      return null;
    }
    return id;
  }

  Future<Uint8List> _fetch(String path, int limit, CancelToken? cancel) async {
    try {
      final result = await transport.fetch(
        origin.resolve(path),
        limit: limit,
        cancel: cancel,
      );
      _check(cancel?.isCancelled != true, 'CANCELLED', 'market', '市场请求已取消');
      _check(result.status == 200, 'OFFLINE', 'market', '市场请求失败，请检查地址与网络');
      _size(result.bytes.length, limit);
      return result.bytes;
    } on PluginProblem {
      rethrow;
    } catch (_) {
      throw const PluginProblem('OFFLINE', 'market', '市场暂不可用，请稍后重试');
    }
  }

  Future<void> refresh(PluginHost host, {CancelToken? cancel}) async {
    host._requireTest();
    host.offline();
    final request = host._marketEpoch;
    final bytes = await _fetch('index.json', _indexLimit, cancel);
    _check(host._marketEpoch == request, 'STALE', 'index', '索引请求已过期');
    host.refresh(bytes);
  }

  Future<PluginPlan> prepare(
    PluginHost host,
    MarketEntry entry, {
    bool rollback = false,
    CancelToken? cancel,
  }) async {
    host._checkCandidate(entry, rollback);
    final bytes = await _fetch(entry.artifact!, entry.size, cancel);
    return host.prepareMarket(entry, bytes, rollback: rollback);
  }
}
