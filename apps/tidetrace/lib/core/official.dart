import 'package:dio/dio.dart';

import 'edition.dart';
import 'network.dart';
import 'store.dart';
import 'values.dart';

class ReadingService {
  ReadingService(
    this.store,
    this.transport, {
    this.onRemindersRemoved,
    this.onWithdrawn,
  });
  final LocalStore store;
  final Transport transport;
  final Future<void> Function(Set<String> keys)? onRemindersRemoved;
  final Future<void> Function(String space, List<Json> entries)? onWithdrawn;
  final Map<String, Future<Edition>> _requests = {};
  final Map<String, CancelToken> _tokens = {};
  final Map<String, Future<Story>> _details = {};

  void cancel(String space) => _tokens[space]?.cancel();

  Future<void> _withdraw(String space, List<Json> entries) async {
    final keys = await store.withdraw(space, entries);
    try {
      if (entries.isNotEmpty) await onWithdrawn?.call(space, entries);
    } finally {
      if (keys.isNotEmpty) await onRemindersRemoved?.call(keys);
    }
  }

  Future<Edition> refresh(String space, Uri origin) =>
      _requests.putIfAbsent(space, () {
        final token = _tokens[space] = CancelToken();
        return _fetch(space, origin, token).whenComplete(() {
          _requests.remove(space);
          _tokens.remove(space);
        });
      });

  Future<Edition> _fetch(String space, Uri origin, CancelToken token) async {
    final url = origin.resolve('/v1/manifest.json');
    final metadata = await store.get('connections', space) ?? {};
    final previous = metadata.integer('sequence');
    final etag = metadata.str('etag');
    final prior = await store.get('editions', space);
    final response = await transport.get(
      url,
      headers: {if (prior != null && etag.isNotEmpty) 'If-None-Match': etag},
      limit: 64 * 1024,
      cancel: token,
    );
    if (response.status == 304 && prior != null) {
      final cached = Edition.parse(
        prior,
        space: space,
        origin: origin,
        previous: previous,
        knownRemoved: await store.removals(space),
      );
      await store.put('connections', space, {
        ...metadata,
        'at': stamp(DateTime.now()),
      });
      return cached;
    }
    final manifestJson = response.ensureOk().json;
    final manifest = IssueManifest.parse(
      origin,
      manifestJson,
      previous: previous,
    );
    final removed = (await transport.get(
      manifest.withdrawals,
      cancel: token,
    )).ensureOk().json;
    await _withdraw(space, manifest.tombstones(removed));
    final home = (await transport.get(
      manifest.home,
      cancel: token,
    )).ensureOk().json;
    final issue = Edition.parse(
      {'manifest': manifestJson, 'home': home, 'withdrawals': removed},
      space: space,
      origin: origin,
      previous: previous,
      knownRemoved: await store.removals(space),
    );
    if (token.isCancelled) throw const UserProblem('已取消刷新');
    await store.commitEdition(issue, etag: response.headers['etag']);
    return issue;
  }

  Future<Story> read(Story story, Uri origin) => _details.putIfAbsent(
    '${story.key}@${story.revision}',
    () => _read(story, origin).whenComplete(() {
      _details.remove('${story.key}@${story.revision}');
    }),
  );

  Future<Story?> cachedArticle(Story story) => store.transaction(() async {
    if (await store.get('gone/${story.space}', story.id) != null) {
      throw const UserProblem('此内容已撤回');
    }
    final row = await store.get('articles', story.key);
    return row == null ? null : Story.restore(row);
  });

  Future<Story> _read(Story story, Uri origin) async {
    final current = await cachedArticle(story);
    if (current != null && (story.isDeal || current.isDeal)) {
      story = current.revision == story.revision && !current.hasDetail
          ? current.withDetail(story.detail)
          : current;
    }
    if (story.hasDetail || story.isPrivate) return story;
    if (current != null &&
        current.revision == story.revision &&
        current.hasDetail) {
      return current;
    }
    final row = await store.get('offline', story.key);
    if (row != null && story.card.flag('allow_offline', true)) {
      final copy = Story.restore(row);
      if (copy.revision == story.revision && copy.hasDetail) {
        return story.withDetail(copy.detail);
      }
    }
    final address = origin.resolve(
      '/v1/items/${identifier(story.id)}/${story.revision}.json',
    );
    final reply = await transport.get(address, limit: 2 * 1024 * 1024);
    if (reply.status == 410) {
      await _withdraw(story.space, [
        {'id': story.id, 'revision': story.revision, 'reason': '来源已撤回'},
      ]);
      await store.put('connections', story.space, {
        ...?(await store.get('connections', story.space)),
        'etag': null,
      });
      throw const UserProblem('来源已撤回此内容');
    }
    final result = story.attach(reply.ensureOk().json);
    if (!await store.cacheDetail(result)) {
      throw const UserProblem('内容已变更，请重新打开');
    }
    if (!result.isDeal) return result;
    final latest = await cachedArticle(result);
    if (latest == null || latest.revision != result.revision) {
      throw const UserProblem('内容已变更，请重新打开');
    }
    return latest;
  }
}
