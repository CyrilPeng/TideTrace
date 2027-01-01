part of 'plugin_sdk.dart';

const _modelResponseLimit = 256 * 1024;

final class WorkshopModel {
  WorkshopModel({required String baseUrl, required String model})
    : _base = _parseBaseUrl(baseUrl),
      model = _parseModelName(model);

  factory WorkshopModel.fromJson(Json json) {
    final data = _fields(json, 'model', {'baseUrl', 'model'});
    return WorkshopModel(
      baseUrl: data.str('baseUrl'),
      model: data.str('model'),
    );
  }

  final Uri _base;
  final String model;

  String get endpoint => _base.toString();
  String get baseUrl => endpoint;
  Uri get uri => _base;
  bool get isLocal => _loopback(_base);
  bool get local => isLocal;

  Json toJson() => {'baseUrl': endpoint, 'model': model};

  static bool _loopback(Uri uri) =>
      const ['localhost', '127.0.0.1', '::1'].contains(uri.host);

  static String _parseModelName(String value) {
    final name = _label(value, 'model', 200);
    _check(!name.contains(RegExp(r'\s')), 'MODEL', 'model', '模型名称不能包含空白字符');
    return name;
  }

  static Uri _parseBaseUrl(String value) {
    final parsed = webUri(value, local: true);
    _check(
      parsed != null && !parsed.hasQuery && !parsed.hasFragment,
      'URL',
      'baseUrl',
      '远程模型须使用 HTTPS，环回模型可使用 HTTP，地址不能带查询或片段',
    );
    final uri = parsed!;
    _check(
      uri.pathSegments.every(
        (segment) =>
            segment != '.' && segment != '..' && !segment.contains(r'\'),
      ),
      'URL',
      'baseUrl',
      '模型地址包含无效路径',
    );
    var path = uri.path;
    while (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    if (path == '/') path = '';
    return uri.replace(path: path);
  }

  Uri _address(String path) {
    final prefix = _base.path;
    return _base.replace(path: prefix.isEmpty ? '/$path' : '$prefix/$path');
  }

  void _validateKey(String? apiKey) {
    if (apiKey == null || apiKey.isEmpty) {
      _check(isLocal, 'AUTH', 'apiKey', '远程模型需要自备 API 密钥');
      return;
    }
    _check(
      apiKey.length <= 512 &&
          apiKey.trim() == apiKey &&
          !_control.hasMatch(apiKey),
      'AUTH',
      'apiKey',
      'API 密钥格式无效',
    );
  }

  Map<String, String> _headers(String? apiKey, {required bool post}) => {
    'Accept': 'application/json',
    if (post) 'Content-Type': 'application/json',
    if (apiKey != null && apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
  };

  Never _cancelled() =>
      throw const PluginProblem('CANCELLED', 'request', '模型请求已取消');

  void _status(Download response) {
    if (response.status >= 200 && response.status < 300) return;
    if (response.status == 401 || response.status == 403) {
      throw const PluginProblem('AUTH', 'apiKey', '模型服务拒绝了授权，请检查 API 密钥');
    }
    if (response.status == 429) {
      throw const PluginProblem('RATE_LIMIT', 'request', '模型服务限流，请稍后重试');
    }
    if (response.status == 408 || response.status == 504) {
      throw const PluginProblem('TIMEOUT', 'request', '模型服务响应超时，请重试');
    }
    throw PluginProblem('OFFLINE', 'request', '模型服务请求失败（${response.status}）');
  }

  Future<Download> _request(
    Transport transport,
    String path, {
    required bool confirmed,
    required String? apiKey,
    required Map<String, String> headers,
    Object? body,
    String method = 'GET',
    CancelToken? cancel,
  }) async {
    _check(confirmed, 'CONSENT', 'confirmed', '请确认本次模型接收方、操作和费用提示');
    _validateKey(apiKey);
    final token = cancel ?? CancelToken();
    if (token.isCancelled) _cancelled();
    try {
      final request = transport.fetch(
        _address(path),
        method: method,
        headers: headers,
        body: body,
        limit: _modelResponseLimit,
        cancel: token,
      );
      final response = await Future.any<Download>([
        request,
        token.whenCancel.then<Download>((_) => _cancelled()),
      ]);
      if (token.isCancelled) _cancelled();
      _check(
        response.bytes.length <= _modelResponseLimit,
        'SIZE',
        'response',
        '模型响应超过大小限制',
      );
      _status(response);
      return response;
    } on PluginProblem catch (problem) {
      if (token.isCancelled && problem.code != 'CANCELLED') _cancelled();
      rethrow;
    } on TimeoutException {
      if (token.isCancelled) _cancelled();
      throw const PluginProblem('TIMEOUT', 'request', '模型服务响应超时，请重试');
    } on UserProblem catch (problem) {
      if (token.isCancelled) _cancelled();
      if (problem.message.contains('超时')) {
        throw const PluginProblem('TIMEOUT', 'request', '模型服务响应超时，请重试');
      }
      throw const PluginProblem('OFFLINE', 'request', '模型服务暂不可用，请检查地址与网络');
    } catch (_) {
      if (token.isCancelled) _cancelled();
      throw const PluginProblem('OFFLINE', 'request', '模型服务暂不可用，请检查地址与网络');
    }
  }

  Json _responseJson(Download response) {
    try {
      return _decode(response.bytes, limit: _modelResponseLimit);
    } on PluginProblem {
      throw const PluginProblem('OUTPUT', 'response', '模型返回的不是有效 JSON 对象');
    }
  }

  Future<List<String>> checkConnection(
    Transport transport, {
    required bool confirmed,
    String? apiKey,
    CancelToken? cancel,
  }) async {
    final response = await _request(
      transport,
      'models',
      confirmed: confirmed,
      apiKey: apiKey,
      headers: _headers(apiKey, post: false),
      cancel: cancel,
    );
    final data = _responseJson(response)['data'];
    _check(data is List, 'OUTPUT', 'response', '模型列表格式无效');
    final models = <String>[];
    for (final entry in data as List) {
      final id = entry is Json ? entry['id'] : null;
      _check(
        id is String &&
            id.isNotEmpty &&
            id.length <= 200 &&
            !_control.hasMatch(id),
        'OUTPUT',
        'response',
        '模型列表包含无效模型标识',
      );
      models.add(id as String);
    }
    return List.unmodifiable(models);
  }

  Future<String> _complete(
    Transport transport, {
    required String systemPrompt,
    required String instruction,
    required bool confirmed,
    String? apiKey,
    CancelToken? cancel,
  }) async {
    final body = jsonEncode({
      'model': model,
      'messages': [
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': instruction},
      ],
      'response_format': {'type': 'json_object'},
    });
    final response = await _request(
      transport,
      'chat/completions',
      method: 'POST',
      body: body,
      confirmed: confirmed,
      apiKey: apiKey,
      headers: _headers(apiKey, post: true),
      cancel: cancel,
    );
    final choices = _responseJson(response)['choices'];
    _check(
      choices is List && choices.isNotEmpty,
      'OUTPUT',
      'response',
      '模型没有返回候选结果',
    );
    final first = (choices as List).first;
    final message = first is Json ? first['message'] : null;
    final content = message is Json ? message['content'] : null;
    _check(
      content is String &&
          content.trim().isNotEmpty &&
          content.length <= _artifactLimit,
      'OUTPUT',
      'response',
      '模型返回内容为空或格式无效',
    );
    return content as String;
  }
}
