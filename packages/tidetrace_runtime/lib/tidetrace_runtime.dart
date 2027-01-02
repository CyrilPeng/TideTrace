import 'dart:async';
import 'dart:isolate';

part 'src/budget.dart';
part 'src/interpreter.dart';
part 'src/lexer.dart';
part 'src/parser.dart';

final class ScriptException implements Exception {
  const ScriptException(this.code, [this.offset]);

  final String code;
  final int? offset;

  String get message => switch (code) {
    'syntax' => '脚本语法不受支持',
    'denied' => '名称、属性或方法未获准使用',
    'type' => '操作的值或参数类型无效',
    'invalidInput' => '输入须为有限的 JSON 数据树',
    'invalidOutput' => '输出含缺失值或非 JSON 数据',
    'sourceLimit' => '脚本过长',
    'depthLimit' => '数据或表达式嵌套过深',
    'stepLimit' => '执行步骤超限',
    'memoryLimit' => '数据分配预算已用完',
    'timeout' => '脚本执行超时',
    'cancelled' => '任务已取消',
    'invalidLimits' => '任务预算配置无效',
    _ => '脚本运行环境不可用',
  };

  @override
  String toString() {
    final location = offset == null ? '' : ' @$offset';
    return 'ScriptException($code$location) $message';
  }
}

final class ScriptRuntime {
  const ScriptRuntime({
    this.maxSourceLength = 16384,
    this.maxSteps = 200000,
    this.maxMemoryBytes = 4 * 1024 * 1024,
    this.timeout = const Duration(seconds: 2),
  });

  final int maxSourceLength;
  final int maxSteps;
  final int maxMemoryBytes;
  final Duration timeout;

  Future<Object?> run(String script, Object? input) =>
      start(script, input).result;

  ScriptTask start(String script, Object? input) =>
      ScriptTask._(this, script, input);

  ScriptTask startValidation(String script) =>
      ScriptTask._(this, script, null, validateOnly: true);
}

final class ScriptTask {
  final _result = Completer<Object?>();
  final _clock = Stopwatch()..start();
  ReceivePort? _messages;
  Isolate? _worker;
  Timer? _timer;

  Future<Object?> get result => _result.future;

  void cancel() => _finish(error: const ScriptException('cancelled'));

  ScriptTask._(
    ScriptRuntime limits,
    String script,
    Object? input, {
    bool validateOnly = false,
  }) {
    try {
      final budget = _Budget(limits, _clock);
      if (script.length > limits.maxSourceLength) {
        throw const ScriptException('sourceLimit');
      }
      budget.text(script.length);
      final snapshot = budget.copyJson(input, inputSide: true);
      budget.checkTime();
      final messages = ReceivePort();
      _messages = messages;
      messages.listen((message) {
        if (_clock.elapsed >= limits.timeout) {
          _timeout();
        } else if (message is ScriptException) {
          _finish(error: message);
        } else if (message case (value: final Object? value)) {
          _finish(value: value);
        } else {
          _finish(error: const ScriptException('unavailable'));
        }
      });
      _timer = Timer(limits.timeout - _clock.elapsed, _timeout);
      unawaited(
        _launch((
          script: script,
          input: snapshot,
          validateOnly: validateOnly,
          budget: budget,
          reply: messages.sendPort,
        )),
      );
    } on ScriptException catch (error) {
      _finish(error: error);
    } on UnsupportedError {
      _finish(error: const ScriptException('unavailable'));
    } catch (_) {
      _finish(error: const ScriptException('invalidInput'));
    }
  }

  Future<void> _launch(_Request request) async {
    try {
      final worker = await Isolate.spawn(
        _execute,
        request,
        paused: true,
        onError: request.reply,
        onExit: request.reply,
      );
      if (_result.isCompleted) {
        worker.kill(priority: Isolate.immediate);
        return;
      }
      _worker = worker;
      if (_clock.elapsed >= request.budget.limits.timeout) {
        _timeout();
        return;
      }
      worker.resume(worker.pauseCapability!);
    } catch (_) {
      _finish(error: const ScriptException('unavailable'));
    }
  }

  void _timeout() => _finish(error: const ScriptException('timeout'));

  void _finish({Object? value, ScriptException? error}) {
    if (_result.isCompleted) return;
    _clock.stop();
    _timer?.cancel();
    _messages?.close();
    _worker?.kill(priority: Isolate.immediate);
    _worker = null;
    _messages = null;
    _timer = null;
    if (error != null) {
      _result.completeError(error);
    } else {
      _result.complete(value);
    }
  }
}

typedef _Request = ({
  String script,
  Object? input,
  bool validateOnly,
  _Budget budget,
  SendPort reply,
});

void _execute(_Request request) {
  final (:script, :input, :validateOnly, :budget, :reply) = request;
  try {
    budget.checkTime();
    final program = _Parser(_Lexer(script, budget)).parse();
    if (validateOnly) Isolate.exit(reply, (value: null));
    final output = _Interpreter(budget, input).run(program);
    final result = budget.copyJson(output, inputSide: false);
    budget.checkTime();
    Isolate.exit(reply, (value: result));
  } on ScriptException catch (error) {
    Isolate.exit(reply, error);
  } catch (_) {
    Isolate.exit(reply, const ScriptException('unavailable'));
  }
}
