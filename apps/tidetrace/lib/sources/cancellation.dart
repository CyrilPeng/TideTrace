part of 'source_sdk.dart';

final class SourceCancellation {
  final _completer = Completer<void>.sync();
  final _tokens = <CancelToken>[];
  final _tasks = <ScriptTask>[];

  bool get isCancelled => _completer.isCompleted;
  Future<void> get future => _completer.future;

  void cancel() {
    if (isCancelled) return;
    _completer.complete();
    for (final token in _tokens) {
      token.cancel('cancelled');
    }
    for (final task in _tasks) {
      task.cancel();
    }
  }

  CancelToken token() {
    throwIfCancelled();
    final token = CancelToken();
    _tokens.add(token);
    if (isCancelled) token.cancel('cancelled');
    return token;
  }

  void throwIfCancelled() {
    if (isCancelled) {
      throw const SourceProblem('CANCELLED', null, '任务已取消');
    }
  }
}

final class SourceTask<T> {
  SourceTask._(this.future, this._cancellation);

  final Future<T> future;
  final SourceCancellation _cancellation;

  void cancel() => _cancellation.cancel();
}

Future<T> _guard<T>(
  Future<T> Function() operation,
  SourceCancellation? cancellation,
  Duration timeout, {
  void Function()? onTimeout,
}) async {
  cancellation?.throwIfCancelled();
  Timer? timer;
  final timeoutCompleter = Completer<void>.sync();
  timer = Timer(timeout, () {
    onTimeout?.call();
    if (!timeoutCompleter.isCompleted) timeoutCompleter.complete();
  });
  try {
    return await Future.any([
      operation(),
      if (cancellation != null)
        cancellation.future.then<T>(
          (_) => throw const SourceProblem('CANCELLED', null, '任务已取消'),
        ),
      timeoutCompleter.future.then<T>(
        (_) => throw const SourceProblem('TIMEOUT', null, '任务执行超时'),
      ),
    ]);
  } finally {
    timer.cancel();
  }
}

Future<Object?> _guardScript(
  ScriptTask task,
  Duration timeout,
  SourceCancellation? cancel, {
  String field = 'script',
}) async {
  cancel?._tasks.add(task);
  try {
    return await _guard(
      () => task.result,
      cancel,
      timeout + const Duration(milliseconds: 20),
      onTimeout: task.cancel,
    );
  } catch (error) {
    throw _sourceError(error, scriptField: field);
  } finally {
    cancel?._tasks.remove(task);
  }
}

Object _sourceError(Object error, {String scriptField = 'script'}) {
  if (error is SourceProblem) return error;
  if (error is ScriptException) {
    final code = switch (error.code) {
      'timeout' => 'TIMEOUT',
      'cancelled' => 'CANCELLED',
      'memoryLimit' || 'sourceLimit' || 'depthLimit' || 'stepLimit' => 'LIMIT',
      'denied' => 'DENIED',
      _ => 'SCRIPT',
    };
    return SourceProblem(code, scriptField, error.message);
  }
  if (error is FormatException) {
    return SourceProblem('FORMAT', null, publicError(error));
  }
  if (error is UserProblem) {
    return SourceProblem('NETWORK', null, publicError(error));
  }
  return const SourceProblem('UNAVAILABLE', null, '来源任务暂时不可用');
}
