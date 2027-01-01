import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/network.dart';
import 'package:tidetrace/core/official.dart';
import 'package:tidetrace/core/store.dart';
import 'package:tidetrace/core/values.dart';

import 'edition_test.dart' show sample, origin;

class Playback implements Transport {
  final data = sample();
  int? detailsStatus;
  bool notModified = false;
  final paths = <String>[];
  @override
  Future<Download> fetch(
    Uri address, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Object? body,
    int limit = 4 * 1024 * 1024,
    CancelToken? cancel,
  }) async {
    expect(address.origin, origin.origin);
    expect(headers.containsKey('Authorization'), isFalse);
    paths.add(address.path);
    final key = address.pathSegments.last.split('.').first;
    if (notModified) {
      expect(headers['If-None-Match'], 'test');
      return Download(304, Uint8List(0));
    }
    final json = data[key] ?? data.record('details')[address.pathSegments[2]];
    return Download(
      data.containsKey(key) ? 200 : detailsStatus ?? 200,
      utf8.encode(jsonEncode(json)),
      {'etag': 'test'},
    );
  }

  @override
  void dispose() {}
}

void main() {
  late Playback http;
  late LocalStore store;
  late ReadingService reader;
  setUp(() {
    http = Playback();
    store = LocalStore.memory();
    reader = ReadingService(store, http);
  });
  tearDown(() async {
    await store.close();
  });
  test('concurrent refresh is coalesced, cache works on 304', () async {
    await Future.wait([
      reader.refresh('news', origin),
      reader.refresh('news', origin),
    ]);
    expect(http.paths.length, 3);
    http.notModified = true;
    final issue = await reader.refresh('news', origin);
    expect(issue.stories.length, 14);
    expect(http.paths.length, 4);
  });
  test('verified withdrawal survives a damaged homepage', () async {
    final issue = await reader.refresh('news', origin);
    final story = await reader.read(issue.stories.first, origin);
    expect(story.hasDetail, isTrue);
    http.data.record('withdrawals')['entries'] = [
      {'id': story.id, 'revision': 4, 'reason': '授权调整'},
    ];
    http.data.record('home')['sequence'] = 0;
    await expectLater(reader.refresh('news', origin), throwsFormatException);
    expect(await store.get('articles', story.key), isNull);
    expect(await store.get('editions', 'news'), isNotNull);
    expect(await store.removals('news'), contains(story.id));
    await expectLater(reader.read(story, origin), throwsA(isA<UserProblem>()));
  });
  test('404 is temporary but 410 invalidates local data', () async {
    final issue = await reader.refresh('news', origin);
    final article = issue.stories.first;
    http.detailsStatus = 404;
    await expectLater(
      reader.read(article, origin),
      throwsA(isA<UserProblem>()),
    );
    expect(await store.get('articles', article.key), isNotNull);
    http.detailsStatus = 410;
    await expectLater(
      reader.read(article, origin),
      throwsA(isA<UserProblem>()),
    );
    expect(await store.get('articles', article.key), isNull);
  });
}
