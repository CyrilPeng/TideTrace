import 'package:test/test.dart';
import 'package:tidetrace_runtime/tidetrace_runtime.dart';

Matcher failsWith(String code) =>
    throwsA(isA<ScriptException>().having((error) => error.code, 'code', code));

void main() {
  const runtime = ScriptRuntime();
  const expensive = 'input.map(row => input.map(value => row + value))';

  test('bounds source, nesting, and unbalanced expression chains', () async {
    await expectLater(runtime.run(' ' * 16385, null), failsWith('sourceLimit'));
    final nested = '(' * 200 + '1' + ')' * 200;
    await expectLater(runtime.run(nested, null), failsWith('depthLimit'));
    await expectLater(
      runtime.run('1+' * 256 + '1', null),
      failsWith('depthLimit'),
    );
    Object? input;
    for (var depth = 0; depth < 100; depth++) {
      input = [input];
    }
    await expectLater(runtime.run('input', input), failsWith('depthLimit'));
  });

  test('rejects impossible budgets and charges input before copying', () async {
    const invalid = ScriptRuntime(maxSteps: -1);
    await expectLater(invalid.run('input', null), failsWith('invalidLimits'));
    const small = ScriptRuntime(maxMemoryBytes: 8192);
    await expectLater(small.run('input', 'x' * 5000), failsWith('memoryLimit'));
    await expectLater(
      small.run('input', List.filled(10000, null)),
      failsWith('memoryLimit'),
    );
    expect(await small.run('input', 'ok'), 'ok');
  });

  test(
    'budgets intermediate strings and fully expanded output aliases',
    () async {
      const small = ScriptRuntime(maxMemoryBytes: 32768);
      final data = {'text': 'x' * 4000, 'items': List.filled(24, true)};
      await expectLater(
        small.run('input.items.map(item => input.text)', data),
        failsWith('memoryLimit'),
      );
      await expectLater(
        small.run('input.items.map(item => input.text + "!").length', data),
        failsWith('memoryLimit'),
      );
      await expectLater(
        small.run('input.items.join(input.text)', data),
        failsWith('memoryLimit'),
      );
    },
  );

  test(
    'charges shared subtrees for every occurrence in the JSON result',
    () async {
      const bounded = ScriptRuntime(maxMemoryBytes: 65536);
      const script = '''
      const pair = [input, input];
      const group = [pair, pair, pair];
      return [group, group, group, group];
    ''';
      await expectLater(
        bounded.run(script, {'body': '潮' * 2000}),
        failsWith('memoryLimit'),
      );
      final result = await bounded.run(script, {'body': '短文'}) as List;
      expect(identical(result.first, result.last), isFalse);
    },
  );

  test(
    'bounds output nesting even when individual expressions are shallow',
    () async {
      final script = StringBuffer('const row0 = input;');
      for (var index = 1; index <= 65; index++) {
        final previous = index - 1;
        script.write('const row$index = [row$previous];');
      }
      script.write('return row65;');
      await expectLater(
        runtime.run(script.toString(), true),
        failsWith('depthLimit'),
      );
    },
  );

  test('charges nested callbacks, even if the final output is tiny', () async {
    const small = ScriptRuntime(maxSteps: 1200);
    await expectLater(
      small.run('$expensive.length', List.filled(80, 1)),
      failsWith('stepLimit'),
    );
    expect(await small.run('input + 1', 2), 3);
  });

  test('enforces a deadline and keeps other tasks running', () async {
    const brief = ScriptRuntime(timeout: Duration(microseconds: 1));
    await expectLater(
      brief.run(expensive, List.filled(1024, 1)),
      failsWith('timeout'),
    );
    expect(await runtime.run('"still reading"', null), 'still reading');
  });

  test(
    'bounds a nested transform with a single deadline for the whole task',
    () async {
      const brief = ScriptRuntime(
        timeout: Duration(milliseconds: 2),
        maxMemoryBytes: 16 * 1024 * 1024,
        maxSteps: 2000000,
      );
      final work = brief.run('$expensive.length', List.filled(650, 1));
      final other = runtime.run('input.title', {'title': '缓存文章'});
      await expectLater(work, failsWith('timeout'));
      expect(await other, '缓存文章');
    },
  );

  test('cancels after dispatch without publishing partial results', () async {
    const large = ScriptRuntime(
      maxSteps: 2000000,
      maxMemoryBytes: 16 * 1024 * 1024,
    );
    final task = large.start('$expensive.length', List.filled(650, 1));
    final completion = expectLater(task.result, failsWith('cancelled'));
    await Future<void>.delayed(Duration.zero);
    task.cancel();
    await completion;
    expect(await large.run('input.slice(1, 3)', [1, 2, 3, 4]), [2, 3]);
  });

  test(
    'cancels only the selected task and ignores repeated cancellation',
    () async {
      final first = runtime.start(expensive, List.filled(1000, 2));
      final second = runtime.start('input + 1', 3);
      final cancelled = expectLater(first.result, failsWith('cancelled'));
      first.cancel();
      first.cancel();
      await cancelled;
      expect(await second.result, 4);
      second.cancel();
      expect(await second.result, 4);
      expect(await runtime.run('input', 'next'), 'next');
    },
  );
}
