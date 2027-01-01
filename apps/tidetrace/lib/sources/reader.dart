part of 'source_sdk.dart';

const _missing = Object();

final class SourceReader {
  SourceReader(
    this.transport, {
    String hostVersion = '1.0.0',
    this.sdkVersion = 1,
    this.limits = const SourceLimits(),
  }) : hostVersion = SourceVersion.parse(hostVersion) {
    _check(sdkVersion > 0, 'COMPATIBILITY', 'sdkVersion', 'SDK 版本须为正整数');
    limits.validate();
  }

  final Transport transport;
  final SourceVersion hostVersion;
  final int sdkVersion;
  final SourceLimits limits;

  Future<SourcePage> list(
    InstalledSource source, {
    int page = 1,
    String? cursor,
    SourceCancellation? cancel,
  }) {
    _active(source.definition);
    _check(source.enabled, 'DISABLED', 'source', '来源已停用');
    return _translate(
      () => _list(
        source.definition,
        source.space,
        source.grantedDomains,
        page,
        cursor,
        cancel,
      ),
    );
  }

  Future<SourcePage> debugList(
    SourceDefinition definition, {
    int page = 1,
    String? cursor,
    Set<String> grantedDomains = const {},
    SourceCancellation? cancel,
  }) {
    _active(definition);
    return _translate(
      () => _list(
        definition,
        _debugSpace(definition),
        grantedDomains,
        page,
        cursor,
        cancel,
      ),
    );
  }

  Future<SourceStory> detail(
    InstalledSource source,
    SourceStory story, {
    SourceCancellation? cancel,
  }) {
    _active(source.definition);
    _check(source.enabled, 'DISABLED', 'source', '来源已停用');
    _check(
      story.space == source.space,
      'IDENTITY',
      'story.space',
      '不能把其他来源的文章交给此详情适配器',
    );
    return _translate(
      () => _detail(source.definition, story, source.grantedDomains, cancel),
    );
  }

  Future<SourceStory> debugDetail(
    SourceDefinition definition,
    SourceStory story, {
    Set<String> grantedDomains = const {},
    SourceCancellation? cancel,
  }) {
    _active(definition);
    _check(
      story.space == _debugSpace(definition),
      'IDENTITY',
      'story.space',
      '调试详情必须使用同一调试来源空间',
    );
    return _translate(() => _detail(definition, story, grantedDomains, cancel));
  }

  Future<SourcePage> _list(
    SourceDefinition definition,
    String space,
    Set<String> grants,
    int page,
    String? cursor,
    SourceCancellation? cancel,
  ) async {
    _check(page > 0, 'FORMAT', 'page', '页码须为正整数');
    _check(
      page == 1 || definition.manifest.capabilities.contains('pagination'),
      'CAPABILITY',
      'pagination',
      '来源未声明分页能力',
    );
    _check(
      cursor == null || cursor.length <= 1024,
      'LIMIT',
      'cursor',
      '分页游标过长',
    );
    final endpoint = definition.list!;
    final uri = _requestUri(
      definition,
      endpoint,
      grants,
      page: page,
      cursor: cursor,
    );
    final response = await _fetch(uri, cancel);
    final value = _json(
      _decode(response, 'response'),
      'response',
      limits.maxJsonDepth,
    );
    final Object? output;
    if (definition.manifest.scripted) {
      output = await _script(definition.listScript!, {
        'response': value,
        'page': page,
        'cursor': cursor,
      }, cancel);
    } else {
      output = value;
    }
    final data = _object(output, 'list.output');
    final rawItems = definition.manifest.scripted
        ? _array(data['items'], 'list.output.items')
        : _array(
            _requiredPath(value, endpoint.str('items'), 'list.items'),
            'list.items',
          );
    _check(
      rawItems.length <= limits.maxItemsPerPage,
      'LIMIT',
      'items',
      '单页条目超过数量限制',
    );
    final stories = <SourceStory>[];
    final identifiers = <String>{};
    for (final raw in rawItems) {
      final item = definition.manifest.scripted
          ? _object(raw, 'list.output.items')
          : _mapStory(_object(raw, 'list.items'), definition.mapping);
      final story = SourceStory.fromCard(space, item);
      _check(identifiers.add(story.id), 'FORMAT', 'items.id', '单页包含重复文章标识');
      stories.add(story);
    }
    final next = definition.manifest.scripted
        ? data['next']
        : endpoint['next'] == null
        ? null
        : _atPath(value, endpoint.str('next'));
    _check(
      next == null ||
          identical(next, _missing) ||
          (next is String && next.isNotEmpty && next.length <= 1024),
      'FORMAT',
      'next',
      '下一页游标须为空或非空字符串',
    );
    cancel?.throwIfCancelled();
    return SourcePage._(
      List.unmodifiable(stories),
      next is String ? next : null,
    );
  }

  Future<SourceStory> _detail(
    SourceDefinition definition,
    SourceStory story,
    Set<String> grants,
    SourceCancellation? cancel,
  ) async {
    _check(definition.hasDetail, 'CAPABILITY', 'detail', '来源未声明详情能力');
    final response = await _fetch(
      _requestUri(definition, definition.detail!, grants, id: story.id),
      cancel,
    );
    final value = _json(
      _decode(response, 'response'),
      'response',
      limits.maxJsonDepth,
    );
    final Object? output;
    if (definition.manifest.scripted) {
      output = await _script(definition.detailScript!, {
        'response': value,
        'id': story.id,
        'story': story.card,
      }, cancel);
    } else {
      output = value;
    }
    final rawDetail = _object(output, 'detail.output');
    final detail = <String, dynamic>{
      ...rawDetail,
      'id': story.id,
      'revision': story.card['revision'],
      'references': rawDetail['references'] ?? const [],
    };
    _checkDepth(detail, limits.maxJsonDepth, 'detail.output');
    final attached = story.toStory().attach(detail);
    cancel?.throwIfCancelled();
    return SourceStory._(
      space: story.space,
      card: story.card,
      detail: attached.detail,
    );
  }

  Future<Download> _fetch(Uri uri, SourceCancellation? cancel) async {
    final token = cancel?.token() ?? CancelToken();
    try {
      final response = await _guard(
        () =>
            transport.fetch(uri, limit: limits.maxResponseBytes, cancel: token),
        cancel,
        limits.requestTimeout,
        onTimeout: () => token.cancel('timeout'),
      );
      response.ensureOk();
      _check(
        response.bytes.length <= limits.maxResponseBytes,
        'LIMIT',
        'response',
        '响应超过大小限制',
      );
      return response;
    } catch (error) {
      throw _sourceError(error);
    }
  }

  Future<Object?> _script(
    String script,
    Json input,
    SourceCancellation? cancel,
  ) async {
    _check(
      utf8.encode(script).length <= limits.maxScriptBytes,
      'LIMIT',
      'script',
      '脚本源码超过大小限制',
    );
    final task = ScriptRuntime(
      maxSourceLength: limits.maxScriptBytes,
      maxSteps: limits.maxScriptSteps,
      maxMemoryBytes: limits.maxScriptMemoryBytes,
      timeout: limits.scriptTimeout,
    ).start(script, input);
    cancel?._tasks.add(task);
    try {
      return await _guard(
        () => task.result,
        cancel,
        limits.scriptTimeout + const Duration(milliseconds: 20),
        onTimeout: task.cancel,
      );
    } catch (error) {
      throw _sourceError(error);
    } finally {
      cancel?._tasks.remove(task);
    }
  }

  Uri _requestUri(
    SourceDefinition definition,
    Json endpoint,
    Set<String> grants, {
    int page = 1,
    String? cursor,
    String? id,
  }) {
    final domains = definition.manifest.domains;
    final requestedOrigin = endpoint['origin'] == null
        ? (domains.length == 1 ? domains.single : null)
        : _origin(endpoint.str('origin'), 'endpoint.origin');
    _check(
      requestedOrigin != null && domains.contains(requestedOrigin),
      'DOMAIN',
      'endpoint.origin',
      '多域名来源必须逐项指定已声明 origin',
    );
    _check(
      grants.contains(requestedOrigin),
      'DOMAIN',
      'domains',
      '域名未获本次任务授权：$requestedOrigin',
    );
    var path = endpoint.str('path');
    path = path.replaceAll('{page}', '$page');
    path = path.replaceAll('{cursor}', Uri.encodeComponent(cursor ?? ''));
    path = path.replaceAll('{id}', Uri.encodeComponent(id ?? ''));
    _check(
      !RegExp(r'\{[a-z_]+\}').hasMatch(path) &&
          (id != null || !endpoint.str('path').contains('{id}')),
      'FORMAT',
      'endpoint.path',
      '请求模板变量与操作不匹配',
    );
    final uri = Uri.parse('$requestedOrigin/').resolve(path);
    _check(
      uri.origin == requestedOrigin && grants.contains(uri.origin),
      'DOMAIN',
      'endpoint.path',
      '请求不能离开已授权 origin',
    );
    return uri;
  }

  void _active(SourceDefinition definition) {
    final manifest = definition.manifest;
    _check(
      manifest.sdkVersion == sdkVersion,
      'COMPATIBILITY',
      'sdk_version',
      '需要 Source SDK ${manifest.sdkVersion}',
    );
    _check(
      hostVersion.compareTo(manifest.minHostVersion) >= 0 &&
          (manifest.maxHostVersion == null ||
              hostVersion.compareTo(manifest.maxHostVersion!) < 0),
      'COMPATIBILITY',
      'host_version',
      '来源与当前宿主版本不兼容',
    );
  }
}

String _debugSpace(SourceDefinition definition) =>
    'source-${stableId('debug:${definition.id}:${definition.digest}')}';

Object? _atPath(Object? root, String path) {
  var current = root;
  for (final match in RegExp(r'[A-Za-z0-9_]+|\[([0-9]+)\]').allMatches(path)) {
    final token = match[0]!;
    if (token.startsWith('[')) {
      if (current is! List) return _missing;
      final index = int.parse(token.substring(1, token.length - 1));
      if (index >= current.length) return _missing;
      current = current[index];
    } else {
      if (current is! Map || !current.containsKey(token)) return _missing;
      current = current[token];
    }
  }
  return current;
}

Object? _requiredPath(Object? root, String path, String field) {
  final value = _atPath(root, path);
  _check(!identical(value, _missing), 'FORMAT', field, '响应缺少指定数据路径');
  return value;
}

Json _mapStory(Json raw, Json mapping) => {
  for (final entry in mapping.entries)
    entry.key: _requiredPath(
      raw,
      entry.value as String,
      'mapping.${entry.key}',
    ),
};

Future<T> _translate<T>(Future<T> Function() operation) async {
  try {
    return await operation();
  } catch (error) {
    throw _sourceError(error);
  }
}
