part of 'source_sdk.dart';

final class SourceFixtures {
  static const repositoryUri = 'https://repo.example/index.json';
  static const contentOrigin = 'https://fixtures.example';

  static List<Json> cards() => [
    for (final (index, title) in ['潮汐档案', '海风来信', '灯塔记录'].indexed)
      {
        'id': 'tide-${index + 1}',
        'revision': 1,
        'kind': 'original',
        'channel': 'synthetic',
        'title': title,
        'publisher': '合成来源实验室',
        'author_id': 'synthetic-author',
        'byline': '合成作者',
        'published_at': '2027-01-0${index + 1}T00:00:00Z',
        'updated_at': '2027-01-0${index + 1}T00:00:00Z',
        'url': 'https://content.example/articles/tide-${index + 1}',
        'summary': '第 ${index + 1} 篇合成文章',
        'ai_assisted': false,
        'space': index == 0 ? 'official' : 'sample',
      },
  ];

  static Json page(int number) {
    final all = cards();
    return {
      'items': number == 1 ? all.take(2).toList() : all.skip(2).toList(),
      'next': number == 1 ? '2' : null,
    };
  }

  static Json detail(String id) => {
    'id': id,
    'revision': 1,
    'blocks': [
      {'type': 'paragraph', 'text': '$id 的合成正文'},
    ],
    'references': const [],
  };

  static Json definitionJson(
    String runtime, {
    String? id,
    String version = '1.0.0',
    int sdkVersion = 1,
    String minHostVersion = '1.0.0',
    String? maxHostVersion,
    List<String> domains = const [contentOrigin],
  }) {
    _check(
      runtime == 'json' || runtime == 'script',
      'FORMAT',
      'runtime',
      '运行路线只能是 json 或 script',
    );
    final sourceId = id ?? 'synthetic-$runtime';
    return {
      'kind': 'source',
      'schema_version': 1,
      'id': sourceId,
      'name': runtime == 'json' ? 'JSON 合成源' : '脚本合成源',
      'author': 'TideTrace Synthetic Lab',
      'version': version,
      'sdk_version': sdkVersion,
      'min_host_version': minHostVersion,
      'max_host_version': ?maxHostVersion,
      'runtime': runtime,
      'domains': domains,
      'capabilities': ['list', 'pagination', 'detail'],
      'list': {
        'path': '/$runtime/page-{page}.json',
        if (runtime == 'json') 'items': 'items',
        if (runtime == 'json') 'next': 'next',
      },
      'detail': {'path': '/$runtime/detail-{id}.json'},
      if (runtime == 'json')
        'mapping': {
          'id': 'id',
          'revision': 'revision',
          'kind': 'kind',
          'channel': 'channel',
          'title': 'title',
          'publisher': 'publisher',
          'author_id': 'author_id',
          'byline': 'byline',
          'published_at': 'published_at',
          'updated_at': 'updated_at',
          'url': 'url',
          'summary': 'summary',
          'ai_assisted': 'ai_assisted',
        }
      else ...{
        'list_script':
            'return {items: input.response.items, next: input.response.next};',
        'detail_script': 'return input.response;',
      },
    };
  }

  static SourceDefinition definition(String runtime) =>
      SourceDefinition.fromJson(definitionJson(runtime));

  static Map<String, List<int>> files() {
    final jsonBytes = _jsonBytes(definitionJson('json'));
    final scriptBytes = _jsonBytes(definitionJson('script'));
    final index = {
      'kind': 'source',
      'schema_version': 1,
      'repository_id': 'synthetic-lab',
      'name': '合成来源实验室',
      'sources': [
        {
          'id': 'synthetic-json',
          'version': '1.0.0',
          'path': 'sources/synthetic-json.json',
          'sha256': _digest(jsonBytes),
        },
        {
          'id': 'synthetic-script',
          'version': '1.0.0',
          'path': 'sources/synthetic-script.json',
          'sha256': _digest(scriptBytes),
        },
      ],
    };
    return {
      repositoryUri: _jsonBytes(index),
      'https://repo.example/sources/synthetic-json.json': jsonBytes,
      'https://repo.example/sources/synthetic-script.json': scriptBytes,
      for (final runtime in ['json', 'script']) ...{
        for (final page in [1, 2])
          '$contentOrigin/$runtime/page-$page.json': _jsonBytes(
            SourceFixtures.page(page),
          ),
        for (final id in ['tide-1', 'tide-2', 'tide-3'])
          '$contentOrigin/$runtime/detail-$id.json': _jsonBytes(detail(id)),
      },
    };
  }

  static SourceRepository repository() =>
      SourceRepository.parse(files()[repositoryUri]!, Uri.parse(repositoryUri));

  static Transport transport() => SourceFixtureTransport(files());
}

final class SourceFixtureTransport implements Transport {
  SourceFixtureTransport(this.files);

  final Map<String, List<int>> files;
  final requests = <Uri>[];

  @override
  Future<Download> fetch(
    Uri address, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Object? body,
    int limit = 4 * 1024 * 1024,
    CancelToken? cancel,
  }) async {
    if (cancel?.isCancelled == true) {
      throw const UserProblem('请求已取消');
    }
    requests.add(address);
    final bytes = files[address.toString()];
    if (bytes == null) return Download(404, Uint8List(0));
    return Download(200, Uint8List.fromList(bytes));
  }

  @override
  void dispose() {}
}

List<int> _jsonBytes(Object? value) =>
    _bytes(const JsonEncoder.withIndent('  ').convert(value));
