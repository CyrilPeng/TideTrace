part of 'source_sdk.dart';

final class SourceScaffold {
  static Map<String, List<int>> json() => project('json');

  static Map<String, List<int>> script() => project('script');

  static Map<String, List<int>> project(String runtime) {
    final definition = SourceFixtures.definitionJson(runtime);
    final sourceBytes = _jsonBytes(definition);
    final repository = {
      'kind': 'source',
      'schema_version': 1,
      'repository_id': 'local-synthetic-lab',
      'name': '本地合成来源仓库',
      'sources': [
        {
          'id': definition['id'],
          'version': definition['version'],
          'path': 'source.json',
          'sha256': _digest(sourceBytes),
        },
      ],
    };
    return {
      'source.json': sourceBytes,
      'repository.json': _jsonBytes(repository),
      'expected.json': _jsonBytes(SourceFixtures.cards()),
      for (final page in [1, 2])
        'fixtures/page-$page.json': _jsonBytes(SourceFixtures.page(page)),
      for (final id in ['tide-1', 'tide-2', 'tide-3'])
        'fixtures/detail-$id.json': _jsonBytes(SourceFixtures.detail(id)),
      'README.md': _bytes('''# TideTrace 合成来源项目

此项目只包含合成数据，不是正式安装，也不连接真实来源。

- `source.json`：Source SDK v1 定义。
- `repository.json`：自设测试仓库索引，包含 `source.json` 的 SHA-256。
- `fixtures/`：两页三条文章及对应详情。
- `expected.json`：两路线共用的预期卡片数据。

在项目目录运行：

```powershell
dart run apps/tidetrace/bin/tidetrace_source.dart check .
dart run apps/tidetrace/bin/tidetrace_source.dart run .
dart run apps/tidetrace/bin/tidetrace_source.dart report . --host 1.0.0
```

发布真实来源时，自行维护仓库并披露全部域名。不要把调试预览当成正式安装。
'''),
    };
  }
}
