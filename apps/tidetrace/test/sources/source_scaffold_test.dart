import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/sources/source_sdk.dart';

void main() {
  test('scaffolds valid JSON and script repositories', () {
    for (final runtime in ['json', 'script']) {
      final files = SourceScaffold.project(runtime);
      final definition = SourceDefinition.parse(files['source.json']!);
      expect(definition.manifest.runtime, runtime);
      final repository = SourceRepository.parse(
        files['repository.json']!,
        Uri.parse('https://repo.example/index.json'),
      );
      final release = repository.release(definition.id, '1.0.0');
      expect(release.sha256, definition.digest);
      expect(files['fixtures/page-1.json'], isNotNull);
      expect(files['fixtures/page-2.json'], isNotNull);
      expect(files['expected.json'], isNotNull);
    }
  });

  test(
    'CLI initializes, checks, runs and reports a synthetic project',
    () async {
      final root = Directory.systemTemp.createTempSync('tidetrace-source-');
      Future<ProcessResult> invoke(List<String> arguments) => Process.run(
        _dartExecutable(),
        ['run', 'bin/tidetrace_source.dart', ...arguments],
        workingDirectory: Directory.current.path,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
        environment: {
          ...Platform.environment,
          'PUB_HOSTED_URL': 'https://pub.dev',
          'HTTP_PROXY': 'http://127.0.0.1:7897',
          'HTTPS_PROXY': 'http://127.0.0.1:7897',
        },
      );

      final initialized = await invoke([
        'init',
        root.path,
        '--runtime',
        'json',
      ]);
      expect(initialized.exitCode, 0, reason: initialized.stderr.toString());
      expect(File('${root.path}/source.json').existsSync(), isTrue);

      final checked = await invoke(['check', root.path, '--host', '1.0.0']);
      expect(checked.exitCode, 0, reason: checked.stderr.toString());
      final checkReport = _outputJson(checked.stdout.toString());
      expect(checkReport['compatible'], isTrue);

      final ran = await invoke(['run', root.path]);
      expect(ran.exitCode, 0, reason: ran.stderr.toString());
      final output = _outputJson(ran.stdout.toString());
      expect(output['pages'], hasLength(2));
      expect(output['detail'], isNotNull);

      final reported = await invoke(['report', root.path, '--host', '1.0.0']);
      expect(reported.exitCode, 0, reason: reported.stderr.toString());
      final compatibility = _outputJson(reported.stdout.toString());
      expect(compatibility['digest'], checkReport['digest']);
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );
}

typedef Json = Map<String, dynamic>;

String _dartExecutable() {
  if (!Platform.isWindows) return 'dart';
  final roots = <String>[
    if (Platform.environment['FLUTTER_ROOT'] != null)
      Platform.environment['FLUTTER_ROOT']!,
    for (final directory in (Platform.environment['PATH'] ?? '').split(';'))
      if (File('$directory/dart.bat').existsSync())
        Directory(directory).parent.path,
  ];
  for (final root in roots) {
    final executable = File('$root/bin/cache/dart-sdk/bin/dart.exe');
    if (executable.existsSync()) return executable.path;
  }
  return 'dart.bat';
}

Json _outputJson(String output) =>
    jsonDecode(output.substring(output.indexOf('{'))) as Json;
