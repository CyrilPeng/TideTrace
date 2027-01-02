import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/reader.dart';
import '../core/edition.dart';
import '../design/widgets.dart';
import '../sources/source_controller.dart';
import '../sources/source_sdk.dart';
import 'home.dart';
import 'tiles.dart';

class ExtensionSourcesScreen extends ConsumerStatefulWidget {
  const ExtensionSourcesScreen({super.key});

  @override
  ConsumerState<ExtensionSourcesScreen> createState() =>
      _ExtensionSourcesScreenState();
}

class _ExtensionSourcesScreenState
    extends ConsumerState<ExtensionSourcesScreen> {
  String? _selected;

  @override
  Widget build(BuildContext context) {
    final sources = ref.watch(sourceProvider);
    final installed = sources.host.installed;
    return Screen(
      title: '第三方扩展源',
      width: 920,
      actions: [
        IconButton(
          onPressed: _addRepository,
          icon: const Icon(Icons.add),
          tooltip: '添加源仓库',
        ),
      ],
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const HintBox(
            '官方不提供第三方源或源仓库。正式安装只能来自你主动添加的仓库；单个定义文件只能隔离调试，不能成为正式源。',
            title: '风险由来源分发方与用户各自承担',
          ),
          const Section('已安装来源'),
          if (installed.isEmpty)
            const Blank('默认没有第三方源', '标准 RSS 请前往“订阅”添加。扩展源适合需要列表、分页或详情映射的来源。'),
          for (final source in installed) ...[
            _InstalledSource(
              source: source,
              selected: _selected == source.space,
              select: () => setState(
                () =>
                    _selected = _selected == source.space ? null : source.space,
              ),
            ),
            if (_selected == source.space)
              _SourceStories(key: ValueKey(source.space), source: source),
          ],
          Section(
            '我的源仓库',
            caption: '${sources.host.repositories.length} 个 · 仓库身份与地址绑定',
          ),
          if (sources.host.repositories.isEmpty)
            const Text('尚未添加仓库。添加后可以选择具体来源版本并逐项确认域名。'),
          for (final repository in sources.host.repositories)
            _Repository(key: ValueKey(repository.id), repository: repository),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: _debug,
            icon: const Icon(Icons.bug_report_outlined),
            label: const Text('隔离调试本地定义'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () => openWebsite(
              context,
              'https://github.com/KnowAndShare-Dev/TideTrace/blob/main/docs/source-sdk.md',
            ),
            icon: const Icon(Icons.menu_book_outlined),
            label: const Text('Source SDK 与自设测试仓库'),
          ),
        ],
      ),
    );
  }

  Future<void> _addRepository() async {
    final controller = TextEditingController();
    final accepted =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('添加第三方源仓库'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: '仓库 index.json 的 HTTPS 地址',
                  ),
                ),
                const SizedBox(height: 12),
                const Text('请只添加你信任的仓库。添加不等于安装，安装每个来源时还会单独核对域名与运行路线。'),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('读取仓库'),
              ),
            ],
          ),
        ) ??
        false;
    if (accepted && mounted) {
      await perform(context, () async {
        final repository = await ref
            .read(sourceProvider)
            .addRepository(controller.text);
        if (mounted) {
          flash(
            context,
            '已添加 ${repository.name}，共 ${repository.sourceIds.length} 个来源',
          );
        }
      });
    }
    controller.dispose();
  }

  Future<void> _debug() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: '扩展源定义', extensions: ['json']),
      ],
    );
    if (file == null || !mounted) return;
    await perform(context, () async {
      final definition = SourceDefinition.parse(await file.readAsBytes());
      if (!mounted) return;
      if (!await confirm(
        context,
        title: '仅在隔离调试中允许这些域名？',
        body:
            '${definition.manifest.domains.join('\n')}\n\n调试授权不继承到正式源，结果不会写入安装表。',
        accept: '开始调试',
      )) {
        return;
      }
      final page = await ref
          .read(sourceProvider)
          .debug(definition, definition.manifest.domains);
      if (mounted) {
        await openPage(
          context,
          Screen(
            title: '隔离调试结果',
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                HintBox(
                  '${definition.manifest.name} · ${definition.manifest.version.text}\n${page.stories.length} 条合成读取结果，未安装来源。',
                ),
                for (final story in page.stories)
                  ListTile(title: Text(story.title), subtitle: Text(story.url)),
              ],
            ),
          ),
        );
      }
    });
  }
}

class _Repository extends ConsumerWidget {
  const _Repository({super.key, required this.repository});
  final SourceRepository repository;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final latest = <String, SourceRelease>{};
    for (final release in repository.releases.values) {
      final current = latest[release.id];
      if (current == null || release.version.compareTo(current.version) > 0) {
        latest[release.id] = release;
      }
    }
    return Surface(
      border: true,
      child: ExpansionTile(
        leading: const Icon(Icons.hub_outlined),
        title: Text(repository.name),
        subtitle: Text('${repository.id} · ${repository.index.host}'),
        children: [
          for (final release in latest.values)
            ListTile(
              title: Text(release.id),
              subtitle: Text(
                '版本 ${release.version.text}\nSHA-256 ${release.sha256}',
              ),
              trailing: FilledButton.tonal(
                onPressed: () => _install(context, ref, release),
                child: const Text('核对安装'),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.remove_circle_outline),
            title: const Text('移除仓库'),
            onTap: () async {
              final controller = ref.read(sourceProvider);
              final accepted = await confirm(
                context,
                title: '移除 ${repository.name}？',
                body: '同时移除这个仓库的所有已安装来源、域名授权与翻页进度。保留本地文章和收藏。再次使用需从原地址添加并重新授权。',
                accept: '确认移除',
                destructive: true,
              );
              if (!accepted || !context.mounted) return;
              await perform(
                context,
                () => controller.removeRepository(repository.id),
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _install(
    BuildContext context,
    WidgetRef ref,
    SourceRelease release,
  ) async {
    await perform(context, () async {
      final sources = ref.read(sourceProvider);
      final plan = await sources.prepare(
        repository.id,
        release.id,
        release.version.text,
      );
      final granted = <String>{};
      var allowRuntime = false;
      if (!context.mounted) return;
      final accepted =
          await showDialog<bool>(
            context: context,
            builder: (context) => StatefulBuilder(
              builder: (context, setDialog) => AlertDialog(
                scrollable: true,
                title: Text('安装 ${plan.definition.manifest.name}'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${plan.definition.manifest.id} · ${plan.definition.version.text}\n作者：${plan.definition.manifest.author}\n路线：${plan.definition.manifest.scripted ? '受限 JavaScript' : '声明式 JSON'}',
                    ),
                    const SizedBox(height: 12),
                    const Text('逐项允许访问域名'),
                    for (final domain in plan.addedDomains)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(domain),
                        value: granted.contains(domain),
                        onChanged: (value) => setDialog(
                          () => value == true
                              ? granted.add(domain)
                              : granted.remove(domain),
                        ),
                      ),
                    if (plan.runtimeEscalation)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('允许声明式来源升级为受限脚本'),
                        subtitle: const Text('这是额外风险变化，不会静默授予'),
                        value: allowRuntime,
                        onChanged: (value) =>
                            setDialog(() => allowRuntime = value == true),
                      ),
                    if (plan.addedDomains.isEmpty) const Text('没有新增域名。'),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed:
                        granted.length == plan.addedDomains.length &&
                            (!plan.runtimeEscalation || allowRuntime)
                        ? () => Navigator.pop(context, true)
                        : null,
                    child: const Text('确认安装'),
                  ),
                ],
              ),
            ),
          ) ??
          false;
      if (accepted) await sources.install(plan, granted, allowRuntime);
    }, success: '来源已安装，可单独刷新');
  }
}

class _InstalledSource extends ConsumerWidget {
  const _InstalledSource({
    required this.source,
    required this.selected,
    required this.select,
  });
  final InstalledSource source;
  final bool selected;
  final VoidCallback select;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sources = ref.read(sourceProvider);
    return Surface(
      border: true,
      child: Column(
        children: [
          ListTile(
            leading: Icon(source.enabled ? Icons.hub : Icons.hub_outlined),
            title: Text(source.definition.manifest.name),
            subtitle: Text(
              '${source.repositoryId} · ${source.definition.version.text}\n${source.definition.manifest.scripted ? '受限脚本' : '声明式 JSON'} · ${source.grantedDomains.length} 个已授权域名',
            ),
            trailing: Switch(
              value: source.enabled,
              onChanged: (value) =>
                  perform(context, () => sources.enable(source, value)),
            ),
            onTap: select,
          ),
          OverflowBar(
            children: [
              TextButton.icon(
                onPressed: source.enabled && !sources.loading(source)
                    ? () {
                        if (!selected) select();
                        perform(context, () async {
                          await sources.refresh(source);
                        }, success: '来源已更新');
                      }
                    : null,
                icon: const Icon(Icons.refresh),
                label: const Text('刷新'),
              ),
              TextButton(
                onPressed: select,
                child: Text(selected ? '收起文章' : '查看文章'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SourceStories extends ConsumerWidget {
  const _SourceStories({super.key, required this.source});
  final InstalledSource source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sources = ref.watch(sourceProvider);
    final model = ref.watch(readerProvider);
    final loading = sources.loading(source);
    final hasNext = sources.canLoadNextPage(source);
    return FutureBuilder<List<Story>>(
      future: sources.stories(source),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Blank('读取本地文章失败', '请稍后重试。');
        }
        final stories = snapshot.data;
        if (stories == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (stories.isEmpty && !hasNext && !loading) {
          return const Blank('尚未读取文章', '点击来源上的刷新，客户端只访问已授权域名。');
        }
        return Column(
          children: [
            const Section('来源文章'),
            if (stories.isNotEmpty)
              StoryGroup(
                items: stories,
                model: model,
                open: (story) => openStory(context, story),
                showArt: false,
              ),
            if (loading)
              const LinearProgressIndicator()
            else if (hasNext)
              TextButton(
                onPressed: () => perform(context, () async {
                  await sources.loadNextPage(source);
                }),
                child: const Text('下一页'),
              ),
          ],
        );
      },
    );
  }
}
