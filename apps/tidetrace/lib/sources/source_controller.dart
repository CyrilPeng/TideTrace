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
  SourceController._(this.store, this.transport, this.host)
    : client = SourceRepositoryClient(transport),
      reader = SourceReader(transport);

  final LocalStore store;
  final Transport transport;
  final SourceHost host;
  final SourceRepositoryClient client;
  final SourceReader reader;

  static Future<SourceController> load(
    LocalStore store,
    Transport transport,
  ) async {
    final state = await store.get('sourceState', 'host');
    return SourceController._(
      store,
      transport,
      SourceHost(hostVersion: '1.0.0', state: state),
    );
  }

  Future<void> _save() async {
    await store.put('sourceState', 'host', host.toJson());
    notifyListeners();
  }

  Future<SourceRepository> addRepository(String value) async {
    final address = requireWeb(value.trim());
    final repository = await host.addRepository(address, client);
    await _save();
    return repository;
  }

  Future<void> removeRepository(String id) async {
    if (host.installed.any((source) => source.repositoryId == id)) {
      throw const UserProblem('请先停用来源；保留安装记录可避免旧仓库替换身份');
    }
    host.removeRepository(id);
    await _save();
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

  Future<SourcePage> refresh(InstalledSource source, {String? cursor}) async {
    final page = await reader.list(source, cursor: cursor);
    await store.apply([
      for (final item in page.stories)
        Mutation('articles', item.key, item.toJson()),
      Mutation('sourcePages', source.space, {
        'next': page.nextCursor,
        'at': stamp(DateTime.now()),
      }),
    ]);
    notifyListeners();
    return page;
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
    await store.cacheDetail(converted);
    return converted;
  }

  Future<SourcePage> debug(SourceDefinition definition, Set<String> domains) =>
      reader.debugList(definition, grantedDomains: domains);
}
