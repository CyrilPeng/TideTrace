part of 'plugin_sdk.dart';

final _digestPattern = RegExp(r'^[0-9a-f]{64}$');

bool _allowsMarketId(String channel, String id) =>
    channel != 'production' || !id.startsWith('demo.');

final class MarketReview {
  MarketReview._(this._data, this.revision, this.actor, this.evidence);

  factory MarketReview._parse(
    Object? value,
    String field,
    String status,
    String sha256,
    String reason,
  ) {
    final json = _fields(value, field, {
      'revision',
      'action',
      'actor',
      'evidence',
      'sha256',
      'reason',
    });
    final revision = _integer(
      json['revision'],
      '$field.revision',
      max: 9007199254740991,
    );
    _check(json['action'] == status, 'REVIEW', '$field.action', '审核动作与版本状态不符');
    final actor = _label(json['actor'], '$field.actor', 80);
    final evidence = _label(json['evidence'], '$field.evidence', 500);
    final address = webUri(evidence);
    _check(
      address != null &&
          address.scheme == 'https' &&
          address.userInfo.isEmpty &&
          !evidence.toLowerCase().startsWith('https://@') &&
          !address.hasQuery &&
          !address.hasFragment,
      'EVIDENCE',
      '$field.evidence',
      '审核证据须为无凭据、查询或片段的 HTTPS 地址',
    );
    _check(
      json['sha256'] == sha256 && json['reason'] == reason,
      'REVIEW',
      field,
      '审核记录须绑定当前制品摘要与公开原因',
    );
    return MarketReview._(json, revision, actor, evidence);
  }

  final Json _data;
  final int revision;
  final String actor;
  final String evidence;
}

final class MarketEntry {
  MarketEntry._(
    this.channel,
    this.manifest,
    this.status,
    this.reason,
    this.artifact,
    this.sha256,
    this.size,
    this.review,
  );

  factory MarketEntry._parse(Object? value, int position, String channel) {
    final field = 'plugins[$position]';
    final json = _fields(
      value,
      field,
      {'manifest', 'status', 'reason', 'sha256', 'size'},
      {'artifact', 'review'},
    );
    final manifest = PluginManifest._parse(json['manifest']);
    _check(
      _allowsMarketId(channel, manifest.id),
      'ID',
      '$field.manifest.id',
      'demo.* 命名空间仅供测试市场使用',
    );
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
    MarketReview? review;
    if (channel == 'production') {
      review = MarketReview._parse(
        json['review'],
        '$field.review',
        status,
        digest,
        reason,
      );
    } else {
      _check(
        !json.containsKey('review'),
        'REVIEW',
        '$field.review',
        '测试频道不携带正式审核记录',
      );
    }
    return MarketEntry._(
      channel,
      manifest,
      status,
      reason,
      status == 'approved' ? expected : null,
      digest,
      size,
      review,
    );
  }

  final String channel;
  final PluginManifest manifest;
  final String status;
  final String reason;
  final String? artifact;
  final String sha256;
  final int size;
  final MarketReview? review;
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
  _MarketIndex._(this.bytes, this.channel, this.revision, this.records);

  factory _MarketIndex.parse(List<int> source, [String channel = 'test']) {
    _check(
      channel == 'test' || channel == 'production',
      'CHANNEL',
      'channel',
      '未知市场频道',
    );
    final bytes = _copyBytes(source, _indexLimit);
    final data = _fields(_decode(bytes, limit: _indexLimit), 'index', {
      'schemaVersion',
      'channel',
      'revision',
      'plugins',
    });
    _integer(data['schemaVersion'], 'schemaVersion');
    _check(data['channel'] == channel, 'CHANNEL', 'channel', '市场频道不匹配');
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
    final reviews = <int>{};
    for (final (position, item) in items.indexed) {
      final record = MarketEntry._parse(item, position, channel);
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
      final review = record.review;
      if (review != null) {
        _check(
          review.revision <= revision && reviews.add(review.revision),
          'REVIEW',
          'plugins[$position].review',
          '审核修订超出索引或重复使用',
        );
      }
      records[manifest._key] = record;
    }
    return _MarketIndex._(bytes, channel, revision, records);
  }

  final Uint8List bytes;
  final String channel;
  final int revision;
  final Map<String, MarketEntry> records;

  void reconcile(_MarketIndex? previous) {
    if (previous == null) return;
    _check(previous.channel == channel, 'CHANNEL', 'channel', '市场频道不匹配');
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
      final sameStatus = entry.status == current.status;
      final sameReview =
          entry.reason == current.reason &&
          _equality.equals(entry.review?._data, current.review?._data);
      final unchanged = matches && sameStatus && sameReview;
      _check(!same || unchanged, 'STALE', 'revision', '同一修订内容发生变化');
      _check(matches, 'SWAP', 'plugins', '同一版本的清单或制品发生变化');
      _check(
        !sameStatus || sameReview,
        'REVIEW',
        'plugins',
        '同状态版本的审核记录与原因不可改写',
      );
      _check(
        !entry.withdrawn || unchanged,
        'WITHDRAWN',
        'plugins',
        '撤回记录不可修改或恢复',
      );
      if (!sameStatus && channel == 'production') {
        final withdrawal = current.review!.revision;
        _check(
          withdrawal > entry.review!.revision &&
              withdrawal >= previous.revision,
          'REVIEW',
          'plugins',
          '撤回事件须晚于原批准事件和上一索引的全部历史',
        );
      }
    }
  }
}

final class PluginMarket {
  PluginMarket(this.transport, Uri origin)
    : channel = 'test',
      origin = _testOrigin(origin);

  PluginMarket.production(this.transport, Uri configuredOrigin)
    : channel = 'production',
      origin = _productionOrigin(configuredOrigin);

  static final officialProductionOrigin = Uri.parse(
    'https://plugins.tidetrace.example/',
  );
  final Transport transport;
  final Uri origin;
  final String channel;

  static Uri _testOrigin(Uri origin) {
    final safe = webUri(origin.toString(), local: true);
    if (safe == null ||
        safe.hasQuery ||
        safe.hasFragment ||
        !{'', '/'}.contains(safe.path)) {
      throw const PluginProblem('URL', 'market', '请使用可信的 HTTPS 市场域名或环回调试地址');
    }
    return safe.replace(path: '/');
  }

  static Uri _productionOrigin(Uri configuredOrigin) {
    final safe = _testOrigin(configuredOrigin);
    _check(
      safe.scheme == 'https' && safe.origin == officialProductionOrigin.origin,
      'URL',
      'market',
      '生产市场只接受编译时固定的官方 HTTPS 地址',
    );
    return officialProductionOrigin;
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
        _reservedId.hasMatch(id) ||
        !_allowsMarketId(channel, id)) {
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
    host._requireChannel(channel);
    host.offline(channel: channel);
    final request = host._marketEpoch[channel];
    final bytes = await _fetch('index.json', _indexLimit, cancel);
    _check(host._marketEpoch[channel] == request, 'STALE', 'index', '索引请求已过期');
    host.refresh(bytes, channel: channel);
  }

  Future<PluginPlan> prepare(
    PluginHost host,
    MarketEntry entry, {
    bool rollback = false,
    CancelToken? cancel,
  }) async {
    _check(entry.channel == channel, 'CHANNEL', 'entry', '市场条目与频道不符');
    host._checkCandidate(entry, rollback);
    final bytes = await _fetch(entry.artifact!, entry.size, cancel);
    return host.prepareMarket(entry, bytes, rollback: rollback);
  }
}
