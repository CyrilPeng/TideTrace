import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/edition.dart';
import 'package:tidetrace/core/network.dart';
import 'package:tidetrace/core/store.dart';
import 'package:tidetrace/core/values.dart';
import 'package:tidetrace/sync/sync.dart';

const time = '2026-01-15T00:00:00.000Z';
const address = 'https://news.example/feed';
final directory = Uri.parse('https://vault.example/my/dav');
final feedId = 'feed-${stableId(address)}';
final story = Story(
  feedId,
  {
    'id': 'article-1',
    'title': '港湾观察',
    'url': 'https://news.example/post/1',
    'published_at': time,
    'summary': '私有摘要',
    'deal': {'claim_url': 'https://news.example/claim'},
  },
  {
    'blocks': [
      {'text': '正文内容'},
    ],
  },
);

Mutation feed({String url = address, String title = '潮汐'}) =>
    Mutation('feeds', 'feed-${stableId(url)}', {
      'url': url,
      'title': title,
      'groups': ['海洋', '观察', '海洋'],
      'at': time,
      'local': '仅本机',
    });

Mutation bookmark(Story item, {String bucket = 'saved'}) =>
    Mutation(bucket, item.key, {...item.metadata.toJson(), 'at': time});

Matcher problem(String part) => throwsA(
  isA<UserProblem>().having((error) => error.message, '提示', contains(part)),
);

class Device {
  Device(this.server, {LocalStore? database})
    : store = database ?? LocalStore.memory() {
    addTearDown(store.close);
  }

  final FakeDav server;
  final LocalStore store;
  late SyncEngine engine = SyncEngine(store, server);

  Future<void> write(List<Mutation> changes) => store.transaction(() async {
    await store.apply(changes);
    await engine.track(changes);
  });

  Future<SyncReport> join() async =>
      engine.confirm(await engine.connect(directory));

  Future<String?> get title async =>
      (await store.get('feeds', feedId))?.str('title');
}

class FakeDav implements Transport {
  String? file;
  int version = 0;
  int reads = 0;
  int writes = 0;
  int races = 0;
  int? failure;
  bool loseReceipt = false;
  bool ignoreWrite = false;
  bool weak = false;
  Future<void> Function()? beforeWrite;
  Future<void> Function()? beforeRead;
  CancelToken? token;
  final requests = <Uri>[];
  final fields = <Map<String, String>>[];
  String get tag => '"$version"';

  @override
  Future<Download> fetch(
    Uri address, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Object? body,
    int limit = 4 * 1024 * 1024,
    CancelToken? cancel,
  }) async {
    requests.add(address);
    fields.add(headers);
    token = cancel;
    final lowered = headers.map(
      (key, value) => MapEntry(key.toLowerCase(), value),
    );
    Download response(int status) => Download(status, Uint8List(0));
    if (failure != null) return response(failure!);
    if (method == 'GET') {
      reads++;
      final action = beforeRead;
      beforeRead = null;
      await action?.call();
      if (file == null) return response(404);
      return Download(200, utf8.encode(file!), {'ETag': weak ? 'W/$tag' : tag});
    }
    if (method != 'PUT') return response(405);
    writes++;
    final action = beforeWrite;
    beforeWrite = null;
    await action?.call();
    if (races > 0) {
      races--;
      return response(412);
    }
    if (file == null
        ? lowered['if-none-match'] != '*'
        : lowered['if-match'] != tag) {
      return response(412);
    }
    if (!ignoreWrite) {
      file = body as String;
      version++;
    }
    if (loseReceipt) {
      loseReceipt = false;
      throw const FormatException('synthetic-sensitive-error');
    }
    return response(204);
  }

  @override
  void dispose() => throw StateError('传输由宿主管理');
}
