import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'values.dart';

class Download {
  const Download(this.status, this.bytes, [this.headers = const {}]);
  final int status;
  final Uint8List bytes;
  final Map<String, String> headers;
  String get text => utf8.decode(bytes);
  Json get json => readObject(text, limit: bytes.length);
}

abstract interface class Transport {
  Future<Download> fetch(
    Uri address, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Object? body,
    int limit = 4 * 1024 * 1024,
    CancelToken? cancel,
  });
  void dispose();
}

class Network implements Transport {
  Network({Dio? client})
    : _dio =
          client ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              sendTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 25),
            ),
          );
  final Dio _dio;

  @override
  Future<Download> fetch(
    Uri address, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Object? body,
    int limit = 4 * 1024 * 1024,
    CancelToken? cancel,
  }) async {
    requireWeb(address.toString(), allowHttp: true);
    final guard = cancel ?? CancelToken();
    final timer = Timer(
      const Duration(seconds: 60),
      () => guard.cancel('timeout'),
    );
    try {
      final response = await _dio.requestUri<ResponseBody>(
        address,
        options: Options(
          responseType: ResponseType.stream,
          method: method,
          headers: headers,
          validateStatus: (status) => status != null,
          followRedirects: false,
          maxRedirects: 0,
        ),
        data: body,
        cancelToken: guard,
      );
      final stream = response.data?.stream;
      final status = response.statusCode ?? 0;
      final fields = {
        for (final pair in response.headers.map.entries)
          pair.key.toLowerCase(): pair.value.join(', '),
      };
      if ((int.tryParse(fields['content-length'] ?? '') ?? 0) > limit) {
        await stream?.listen(null).cancel();
        throw const UserProblem('响应超过大小限制');
      }
      final buffer = BytesBuilder(copy: false);
      if (stream != null) {
        await for (final chunk in stream.timeout(const Duration(seconds: 25))) {
          if (guard.isCancelled) throw const UserProblem('请求已取消');
          if (chunk.length > limit - buffer.length) {
            throw const UserProblem('响应超过大小限制');
          }
          buffer.add(chunk);
        }
      }
      return Download(status, buffer.takeBytes(), fields);
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel) {
        throw const UserProblem('请求已取消或超时');
      }
      throw const UserProblem('无法连接，请检查网络、地址与证书');
    } on TimeoutException {
      throw const UserProblem('读取超时，请重试');
    } finally {
      timer.cancel();
    }
  }

  @override
  void dispose() => _dio.close(force: true);
}

extension Requests on Transport {
  Future<Download> get(
    Uri address, {
    Map<String, String> headers = const {},
    int limit = 4 * 1024 * 1024,
    CancelToken? cancel,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final result = await fetch(
        address,
        headers: headers,
        limit: limit,
        cancel: cancel,
      );
      if (result.status == 429) {
        final wait = int.tryParse(result.headers['retry-after'] ?? '');
        throw UserProblem(
          wait != null && wait > 0 ? '请求过于频繁，请 $wait 秒后重试' : '服务限流，请稍后重试',
        );
      }
      if (result.status < 500 || attempt == 1) return result;
      await Future<void>.delayed(const Duration(milliseconds: 450));
    }
    throw const UserProblem('读取失败');
  }
}

extension Status on Download {
  Download ensureOk() {
    if (status >= 200 && status < 300) return this;
    if (status >= 300 && status < 400) {
      throw const UserProblem('地址发生跳转，请核对新地址后重试');
    }
    if (status == 401 || status == 403) throw const UserProblem('访问被拒绝，请检查授权');
    if (status == 404) throw const UserProblem('暂未找到内容');
    if (status == 410) throw const UserProblem('此内容已被撤回');
    if (status == 429) throw const UserProblem('服务限流，请稍后重试');
    throw UserProblem('请求未完成（$status）');
  }
}
