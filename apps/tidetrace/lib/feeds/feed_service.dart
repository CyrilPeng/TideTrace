import '../core/edition.dart';
import '../core/network.dart';
import '../core/store.dart';
import '../core/values.dart';
import 'feeds.dart';

String feedSpace(String url) => 'feed-${stableId(url)}';

class FeedService {
  const FeedService(this.store, this.transport);
  final LocalStore store;
  final Transport transport;

  Future<FeedTarget> probe(String value) async {
    final address = normalizeFeedUri(value);
    final response = await transport.get(address, limit: 2 * 1024 * 1024);
    final parsed = parseFeed(response.ensureOk().text, address);
    return FeedTarget(
      title: parsed.title.isEmpty ? address.host : parsed.title,
      url: address.toString(),
      groups: const [],
    );
  }

  Future<void> importTargets(Iterable<FeedTarget> targets) async {
    final changes = <Mutation>[];
    for (final target in targets) {
      final address = normalizeFeedUri(target.url).toString();
      final id = feedSpace(address);
      final previous = await store.get('feeds', id);
      changes.add(
        Mutation('feeds', id, {
          'url': address,
          'title': target.title.trim().isEmpty
              ? Uri.parse(address).host
              : target.title.trim(),
          'groups': target.groups.toSet().toList(),
          'at': previous?.str('at') ?? stamp(DateTime.now()),
        }),
      );
    }
    await store.apply(changes);
  }

  Future<int> refresh(Json feed) async {
    final id = feed.require('url');
    final address = normalizeFeedUri(id);
    final space = feedSpace(address.toString());
    final response = await transport.get(address, limit: 2 * 1024 * 1024);
    final parsed = parseFeed(response.ensureOk().text, address);
    final fetched = stamp(DateTime.now());
    final updates = <Mutation>[];
    for (final entry in parsed.entries) {
      final storyId = stableId(entry.id);
      final published = entry.publishedAt;
      final card = <String, dynamic>{
        'id': storyId,
        'revision': 1,
        'kind': 'brief',
        'channel': 'subscriptions',
        'title': entry.title,
        'summary': entry.summary,
        'publisher': parsed.title.isEmpty ? feed.str('title') : parsed.title,
        if (entry.author.isNotEmpty) 'byline': entry.author,
        'published_at': stamp(
          published ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        ),
        'updated_at': published == null ? fetched : stamp(published),
        'url': entry.url ?? address.toString(),
        'ai_assisted': false,
        'allow_offline': true,
      };
      final story = Story(space, card, {
        'blocks': entry.blocks,
        'references': const [],
      });
      updates.add(Mutation('articles', story.key, story.toJson()));
    }
    updates.add(
      Mutation('feedStates', space, {
        'at': fetched,
        'count': parsed.entries.length,
        'title': parsed.title,
      }),
    );
    await store.apply(updates);
    return parsed.entries.length;
  }
}
