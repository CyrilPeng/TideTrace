import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../core/edition.dart';
import '../core/network.dart';
import '../core/store.dart';
import '../core/values.dart';
import 'source_sdk.dart';

final sourceProvider = ChangeNotifierProvider<SourceController>((ref) {
  throw StateError('扩展源宿主尚未初始化');
});

class SourceController extends ChangeNotifier {
  SourceController._(
    this.store,
    this.transport,
    this.host,
    this._pages,
    this._bindings,
  ) : client = SourceRepositoryClient(transport),
      reader = SourceReader(transport);

  final LocalStore store;
  final Transport transport;
  final SourceHost host;
  final SourceRepositoryClient client;
  final SourceReader reader;
  final Map<String, Json> _pages;
  final Map<String, Json> _bindings;
  final _loading = <String>{};

  static Future<SourceController> load(
    LocalStore store,
    Transport transport,
  ) async {
    final state = await store.get('sourceState', 'host');
    return SourceController._(
      store,
      transport,
      SourceHost(hostVersion: '1.0.0', state: state),
      await store.list('sourcePages'),
      await store.list('sourceBindings'),
    );
  }

  Future<void> _save() async {
    await store.put('sourceState', 'host', host.toJson());
    notifyListeners();
  }

  Future<SourceRepository> addRepository(String value) async {
    final address = requireWeb(value.trim());
    final repository = await host.addRepository(
      address,
      client,
      acceptsIdentity: (candidate) {
        final binding = _bindings[stableId(candidate.id)];
        return binding == null ||
            binding['index'] == stableId(candidate.index.toString());
      },
    );
    await _save();
    return repository;
  }

  Future<void> removeRepository(String id) async {
    final repository = host.repositories
        .where((entry) => entry.id == id)
        .firstOrNull;
    if (repository == null) return;
    final spaces = [
      for (final source in host.installed)
        if (source.repositoryId == id) source.space,
    ];
    final bindingKey = stableId(id);
    if (spaces.isNotEmpty) {
      _bindings[bindingKey] = {'index': stableId(repository.index.toString())};
    }
    host.removeRepository(id);
    for (final space in spaces) {
      _pages.remove(space);
    }
    await store.apply([
      Mutation('sourceState', 'host', host.toJson()),
      if (spaces.isNotEmpty)
        Mutation('sourceBindings', bindingKey, _bindings[bindingKey]),
      for (final space in spaces) Mutation.remove('sourcePages', space),
    ]);
    notifyListeners();
  }

  Future<SourceInstallPlan> prepare(
    String repositoryId,
    String sourceId,
    String version,
  ) => host.prepareInstall(repositoryId, sourceId, version, client);

  Future<void> install(
    SourceInstallPlan plan,
    Set<String> domains,
    bool allowRuntimeChange,
  ) async {
    host.confirmInstall(
      plan,
      confirmed: true,
      grantedDomains: domains,
      allowRuntimeChange: allowRuntimeChange,
    );
    await _save();
  }

  Future<void> enable(InstalledSource source, bool value) async {
    if (value) {
      host.enable(source.repositoryId, source.definition.id);
    } else {
      host.disable(source.repositoryId, source.definition.id);
    }
    await _save();
  }

  bool loading(InstalledSource source) => _loading.contains(source.space);

  ({int page, String cursor})? _nextPage(InstalledSource source) {
    final saved = _pages[source.space];
    if (saved == null ||
        saved['digest'] != source.definition.digest ||
        !source.enabled ||
        !source.definition.manifest.capabilities.contains('pagination')) {
      return null;
    }
    final nextPage = saved.integer('page') + 1;
    final cursor = saved.str('next');
    if (nextPage <= 1 || !SourcePage.validCursor(cursor)) {
      return null;
    }
    return (page: nextPage, cursor: cursor);
  }

  bool canLoadNextPage(InstalledSource source) => _nextPage(source) != null;

  Future<SourcePage> refresh(InstalledSource source, {String? cursor}) =>
      cursor == null
      ? _loadPage(source, 1, null)
      : loadNextPage(source, cursor: cursor);

  Future<SourcePage> loadNextPage(
    InstalledSource source, {
    String? cursor,
  }) async {
    final next = _nextPage(source);
    if (next == null || (cursor != null && cursor != next.cursor)) {
      throw const SourceProblem('STALE', 'cursor', '没有可用的下一页，请重新刷新来源');
    }
    return _loadPage(source, next.page, next.cursor);
  }

  void _requireCurrent(InstalledSource source) {
    if (!host.installed.contains(source)) {
      throw const SourceProblem('STALE', 'source', '来源已变更，请重新刷新');
    }
  }

  Future<SourcePage> _loadPage(
    InstalledSource source,
    int number,
    String? cursor,
  ) async {
    _requireCurrent(source);
    final space = source.space;
    if (!_loading.add(space)) {
      throw const SourceProblem('BUSY', 'page', '来源正在读取中');
    }
    notifyListeners();
    try {
      final page = await reader.list(source, page: number, cursor: cursor);
      _requireCurrent(source);
      final progress = <String, dynamic>{
        'digest': source.definition.digest,
        'page': number,
        'next': page.nextCursor,
        'at': stamp(DateTime.now()),
      };
      await store.transaction(() async {
        final updates = <Mutation>[];
        for (final item in page.stories) {
          var story = item.toStory();
          final saved = await store.get('articles', story.key);
          if (saved != null) {
            final previous = Story.restore(saved);
            if (story.revision < previous.revision) {
              throw const SourceProblem('STALE', 'revision', '文章修订回退，已保留原内容');
            }
            if (story.revision == previous.revision && previous.hasDetail) {
              story = story.withDetail(previous.detail);
            }
          }
          updates.add(Mutation('articles', story.key, story.toJson()));
        }
        updates.add(Mutation('sourcePages', space, progress));
        _requireCurrent(source);
        await store.apply(updates);
      });
      _pages[space] = progress;
      return page;
    } finally {
      _loading.remove(space);
      notifyListeners();
    }
  }

  Future<List<Story>> stories(InstalledSource source) async {
    final rows = await store.list('articles');
    return rows.values
        .map(Story.restore)
        .where((story) => story.space == source.space)
        .toList();
  }

  Future<Story> detail(Story story) async {
    if (story.hasDetail) return story;
    final source = host.installed
        .where((item) => item.space == story.space)
        .firstOrNull;
    if (source == null) throw const UserProblem('该第三方来源已不可用');
    final result = await reader.detail(
      source,
      SourceStory.fromCard(story.space, story.card, story.detail),
    );
    final converted = result.toStory();
    _requireCurrent(source);
    if (!await store.cacheDetail(converted)) {
      throw const SourceProblem('STALE', 'detail', '文章已变更，请重新打开');
    }
    return converted;
  }

  Future<SourcePage> debug(SourceDefinition definition, Set<String> domains) =>
      reader.debugList(definition, grantedDomains: domains);
}
