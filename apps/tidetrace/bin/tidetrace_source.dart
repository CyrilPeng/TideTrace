import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as paths;
import 'package:tidetrace/sources/source_sdk.dart';

typedef Json = Map<String, dynamic>;

Future<void> main(List<String> arguments) async {
  try {
    if (arguments.isEmpty) _usage();
    final command = arguments.first;
    final rest = arguments.skip(1).toList();
    final directory = rest.where((item) => !item.startsWith('--')).firstOrNull;
    if (directory == null) _usage();
    switch (command) {
      case 'init':
        _init(directory, _option(rest, '--runtime') ?? 'json');
      case 'check':
        _checkProject(directory, rest);
      case 'run':
        await _runProject(directory);
      case 'report':
        _report(directory, rest);
      default:
        _usage();
    }
  } on SourceProblem catch (error) {
    stderr.writeln(error);
    exitCode = 2;
  } on FormatException catch (error) {
    stderr.writeln('FORMAT · ${error.message}');
    exitCode = 2;
  } on FileSystemException catch (error) {
    stderr.writeln('IO · ${error.message}');
    exitCode = 2;
  }
}

Never _usage() {
  throw const FormatException(
    '用法：tidetrace_source <init|check|run|report> <目录> [--runtime json|script] [--host 版本]',
  );
}

String? _option(List<String> arguments, String name) {
  final index = arguments.indexOf(name);
  if (index < 0) return null;
  if (index + 1 >= arguments.length) {
    throw FormatException('$name 缺少取值');
  }
  return arguments[index + 1];
}

File _file(Directory root, String name) {
  final base = paths.normalize(root.absolute.path);
  final path = paths.normalize(paths.join(base, name));
  if (!paths.isWithin(base, path)) {
    throw const FormatException('项目路径越界');
  }
  return File(path);
}

void _init(String path, String runtime) {
  final root = Directory(path);
  final files = SourceScaffold.project(runtime);
  for (final entry in files.entries) {
    final file = _file(root, entry.key);
    if (file.existsSync()) {
      throw FormatException('拒绝覆盖已有文件：${entry.key}');
    }
  }
  for (final entry in files.entries) {
    final file = _file(root, entry.key);
    file.createSync(recursive: true);
    file.writeAsBytesSync(entry.value, flush: true);
  }
  stdout.writeln('已创建 $runtime 合成来源项目：${root.path}');
}

SourceDefinition _definition(String path) {
  final file = _file(Directory(path), 'source.json');
  return SourceDefinition.parse(file.readAsBytesSync());
}

void _checkProject(String path, List<String> arguments) {
  final definition = _definition(path);
  final report = _compatibility(
    definition,
    _option(arguments, '--host') ?? '1.0.0',
  );
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
  if (report['compatible'] != true) exitCode = 2;
}

Future<void> _runProject(String path) async {
  final definition = _definition(path);
  final transport = SourceFixtures.transport();
  final reader = SourceReader(transport);
  final grants = definition.manifest.domains;
  final pages = <Json>[];
  var page = 1;
  String? cursor;
  do {
    final result = await reader.debugList(
      definition,
      page: page,
      cursor: cursor,
      grantedDomains: grants,
    );
    pages.add(result.toJson());
    cursor = result.nextCursor;
    page++;
  } while (cursor != null && page <= 2);
  final first = await reader.debugList(definition, grantedDomains: grants);
  if (first.stories.isEmpty) throw const FormatException('合成列表为空');
  final detail = await reader.debugDetail(
    definition,
    first.stories.first,
    grantedDomains: grants,
  );
  stdout.writeln(
    const JsonEncoder.withIndent('  ').convert({
      'source': definition.id,
      'runtime': definition.manifest.runtime,
      'pages': pages,
      'detail': detail.toJson(),
    }),
  );
  transport.dispose();
}

void _report(String path, List<String> arguments) =>
    _checkProject(path, arguments);

Json _compatibility(SourceDefinition definition, String hostVersion) {
  final host = SourceHost(hostVersion: hostVersion);
  final reason = host.incompatibility(definition);
  return {
    'schema_version': 1,
    'source': definition.id,
    'version': definition.version.text,
    'digest': definition.digest,
    'runtime': definition.manifest.runtime,
    'host_version': hostVersion,
    'sdk_version': definition.manifest.sdkVersion,
    'compatible': reason == null,
    'reason': reason,
    'domains': definition.manifest.domains.toList()..sort(),
    'capabilities': definition.manifest.capabilities.toList()..sort(),
  };
}
