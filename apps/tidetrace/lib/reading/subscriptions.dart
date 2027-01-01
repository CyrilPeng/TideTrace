import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../core/edition.dart';
import '../core/reader.dart';
import '../core/values.dart';
import '../design/design.dart';
import '../design/widgets.dart';
import '../feeds/feeds.dart';
import 'home.dart';
import 'tiles.dart';

class SubscriptionsScreen extends ConsumerStatefulWidget {
  const SubscriptionsScreen({super.key});

  @override
  ConsumerState<SubscriptionsScreen> createState() =>
      _SubscriptionsScreenState();
}

class _SubscriptionsScreenState extends ConsumerState<SubscriptionsScreen> {
  String _source = 'all';
  String _group = '';
  bool _unreadOnly = false;

  Future<List<Story>> _stories(ReaderModel model) async {
    final rows = await model.store.list('articles');
    return rows.values
        .map(Story.restore)
        .where((story) => story.isPrivate)
        .toList()
      ..sort(
        (left, right) =>
            (right.published ?? DateTime.fromMillisecondsSinceEpoch(0))
                .compareTo(
                  left.published ?? DateTime.fromMillisecondsSinceEpoch(0),
                ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final model = ref.watch(readerProvider);
    final feeds = model.entries('feeds');
    final groups =
        feeds.values.expand((feed) => feed.strings('groups')).toSet().toList()
          ..sort();
    return Scaffold(
      appBar: AppBar(
        title: const Text('我的订阅'),
        actions: [
          IconButton(
            onPressed: () => _importOpml(),
            icon: const Icon(Icons.upload_file_outlined),
            tooltip: '导入 OPML',
          ),
          IconButton(
            onPressed: () => _addFeed(),
            icon: const Icon(Icons.add),
            tooltip: '添加 RSS / Atom / JSON Feed',
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final children = [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${feeds.length} 个来源 · 只保存在本机',
                        style: context.type.bodyMedium,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: feeds.isEmpty || model.loading('subscriptions')
                          ? null
                          : () => perform(context, model.refreshSubscriptions),
                      icon: model.loading('subscriptions')
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh),
                      label: const Text('刷新'),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      selected: _source == 'all' && !_unreadOnly,
                      showCheckmark: false,
                      label: const Text('全部'),
                      onSelected: (_) => setState(() {
                        _source = 'all';
                        _unreadOnly = false;
                      }),
                    ),
                    ChoiceChip(
                      selected: _unreadOnly,
                      showCheckmark: false,
                      label: const Text('未读'),
                      onSelected: (_) => setState(() {
                        _unreadOnly = true;
                        _source = 'all';
                      }),
                    ),
                    for (final group in groups)
                      ChoiceChip(
                        selected: _group == group,
                        showCheckmark: false,
                        label: Text(group),
                        onSelected: (_) => setState(() {
                          _group = _group == group ? '' : group;
                          _source = 'all';
                        }),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.tune, size: 18),
                      label: const Text('管理来源'),
                      onPressed: _manageSources,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: FutureBuilder<List<Story>>(
                  future: _stories(model),
                  builder: (context, snapshot) {
                    if (!snapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final allowedSources = feeds.entries
                        .where(
                          (entry) =>
                              _group.isEmpty ||
                              entry.value.strings('groups').contains(_group),
                        )
                        .map((entry) => entry.key)
                        .toSet();
                    final stories = snapshot.data!.where((story) {
                      if (_unreadOnly && model.read(story)) return false;
                      if (_source != 'all' && story.space != _source) {
                        return false;
                      }
                      return _group.isEmpty ||
                          allowedSources.contains(story.space);
                    }).toList();
                    if (feeds.isEmpty) {
                      return Blank(
                        '从这里开始自己的阅读',
                        '添加 RSS、Atom 或 JSON Feed，也可以一次导入 OPML。官方频道不会出现在你的订阅清单里。',
                        icon: Icons.rss_feed,
                        action: FilledButton.icon(
                          onPressed: _addFeed,
                          icon: const Icon(Icons.add),
                          label: const Text('添加第一个订阅'),
                        ),
                      );
                    }
                    if (stories.isEmpty) {
                      return Blank(
                        '还没有匹配的文章',
                        '添加来源后主动刷新；筛选条件不会改动或删除已保存的文章。',
                        action: TextButton(
                          onPressed: () => setState(() {
                            _source = 'all';
                            _group = '';
                            _unreadOnly = false;
                          }),
                          child: const Text('清除筛选'),
                        ),
                      );
                    }
                    return ListView(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
                      children: [
                        StoryGroup(
                          items: stories,
                          model: model,
                          open: (story) => openStory(context, story),
                          showArt: false,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ];
            return Column(children: children);
          },
        ),
      ),
    );
  }

  Future<void> _addFeed() async {
    final controller = TextEditingController();
    final model = ref.read(readerProvider);
    FeedTarget? preview;
    String? error;
    var checking = false;
    final accepted =
        await showDialog<bool>(
          context: context,
          builder: (context) => StatefulBuilder(
            builder: (context, setDialog) => AlertDialog(
              title: const Text('添加订阅'),
              content: SizedBox(
                width: 480,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: controller,
                      autofocus: true,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: '订阅地址',
                        hintText: 'https://example.com/feed.xml',
                      ),
                      onSubmitted: (_) async => _probe(
                        model,
                        controller.text,
                        (target, problem) => setDialog(() {
                          preview = target;
                          error = problem;
                          checking = false;
                        }),
                        () => setDialog(() => checking = true),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (checking) const LinearProgressIndicator(),
                    if (error != null)
                      Text(
                        error!,
                        style: TextStyle(color: context.colors.error),
                      ),
                    if (preview != null)
                      HintBox(
                        '${preview!.title}\n${preview!.url}',
                        title: '预览成功，尚未添加',
                        icon: Icons.rss_feed,
                      ),
                    const SizedBox(height: 8),
                    const Text(
                      '支持 RSS 2.0、Atom 和 JSON Feed。设备直接连接该来源；私密地址只在你的设备上使用。',
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('取消'),
                ),
                TextButton(
                  onPressed: checking
                      ? null
                      : () => _probe(
                          model,
                          controller.text,
                          (target, problem) => setDialog(() {
                            preview = target;
                            error = problem;
                            checking = false;
                          }),
                          () => setDialog(() => checking = true),
                        ),
                  child: const Text('检查'),
                ),
                FilledButton(
                  onPressed: preview == null
                      ? null
                      : () => Navigator.pop(context, true),
                  child: const Text('确认添加'),
                ),
              ],
            ),
          ),
        ) ??
        false;
    if (accepted && preview != null && mounted) {
      await perform(context, () async {
        await model.feeds.importTargets([preview!]);
        await model.reload();
      }, success: '已添加订阅，可刷新获取文章');
    }
    controller.dispose();
  }

  Future<void> _probe(
    ReaderModel model,
    String value,
    void Function(FeedTarget?, String?) done,
    VoidCallback start,
  ) async {
    start();
    try {
      done(await model.feeds.probe(value), null);
    } catch (exception) {
      done(null, publicError(exception));
    }
  }

  Future<void> _importOpml() async {
    final model = ref.read(readerProvider);
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'OPML', extensions: ['opml', 'xml']),
      ],
    );
    if (file == null || !mounted) return;
    try {
      final plan = parseOpml(
        await file.readAsString(),
        existing: model
            .entries('feeds')
            .values
            .map((feed) => feed.str('url'))
            .toSet(),
      );
      if (!mounted) return;
      final accepted = await confirm(
        context,
        title: '预览订阅导入',
        body:
            '新增 ${plan.additions.length} 个来源\n重复 ${plan.duplicates.length} 个\n无法识别 ${plan.errors.length} 个\n\n确认后只写入新增来源，原分组会保留。取消不会修改任何数据。',
        accept: '导入 ${plan.additions.length} 个来源',
      );
      if (accepted && mounted) {
        await perform(context, () async {
          await model.feeds.importTargets(plan.additions);
          await model.reload();
        }, success: '导入完成，可刷新所有来源');
      }
    } catch (error) {
      if (mounted) flash(context, publicError(error));
    }
  }

  Future<void> _manageSources() async {
    final model = ref.read(readerProvider);
    await openPage(
      context,
      _SourcesPage(model: model, refresh: () => setState(() {})),
    );
  }
}

class _SourcesPage extends StatefulWidget {
  const _SourcesPage({required this.model, required this.refresh});
  final ReaderModel model;
  final VoidCallback refresh;

  @override
  State<_SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends State<_SourcesPage> {
  @override
  Widget build(BuildContext context) {
    final feeds = widget.model.entries('feeds').entries.toList();
    return Screen(
      title: '管理来源',
      actions: [
        IconButton(
          onPressed: _export,
          icon: const Icon(Icons.download_outlined),
          tooltip: '导出 OPML',
        ),
      ],
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const HintBox('每个来源独立连接。某个来源失败不会影响其他订阅，也不会触发官方频道请求。'),
          const SizedBox(height: 12),
          for (final entry in feeds)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Surface(
                border: true,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.rss_feed),
                      title: Text(entry.value.str('title')),
                      subtitle: Text(
                        '${Uri.parse(entry.value.str('url')).host}\n${entry.value.strings('groups').join(' / ')}',
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: '移除来源',
                        onPressed: () => _remove(entry.key),
                      ),
                    ),
                    if (widget.model.record('feedErrors', entry.key) != null)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: HintBox(
                          widget.model
                              .record('feedErrors', entry.key)!
                              .str('message'),
                          warning: true,
                        ),
                      ),
                    OverflowBar(
                      children: [
                        TextButton.icon(
                          onPressed: () => _refreshOne(entry.value),
                          icon: const Icon(Icons.refresh),
                          label: const Text('单独刷新'),
                        ),
                        TextButton.icon(
                          onPressed: () => _edit(entry.key, entry.value),
                          icon: const Icon(Icons.edit_outlined),
                          label: const Text('名称与分组'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _refreshOne(Json feed) async {
    await perform(context, () async {
      await widget.model.feeds.refresh(feed);
      await widget.model.reload();
      widget.refresh();
      if (mounted) setState(() {});
    }, success: '来源已更新');
  }

  Future<void> _remove(String id) async {
    if (!await confirm(
      context,
      title: '移除此订阅？',
      body: '移除来源不会删除已收藏、稍后读或主动离线的文章。',
      accept: '移除',
      destructive: true,
    )) {
      return;
    }
    if (!mounted) return;
    await perform(context, () async {
      await widget.model.removeFeed(id);
      widget.refresh();
      if (mounted) setState(() {});
    });
  }

  Future<void> _edit(String id, Json feed) async {
    final title = TextEditingController(text: feed.str('title'));
    final groups = TextEditingController(
      text: feed.strings('groups').join('，'),
    );
    final accepted =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('编辑来源'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: title,
                  decoration: const InputDecoration(labelText: '显示名称'),
                ),
                TextField(
                  controller: groups,
                  decoration: const InputDecoration(labelText: '分组，用逗号分隔'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('保存'),
              ),
            ],
          ),
        ) ??
        false;
    if (accepted && mounted) {
      await perform(context, () async {
        await widget.model.put('feeds', id, {
          ...feed,
          'title': title.text.trim().isEmpty
              ? Uri.parse(feed.str('url')).host
              : title.text.trim(),
          'groups': groups.text
              .split(RegExp(r'[,，]'))
              .map((group) => group.trim())
              .where((group) => group.isNotEmpty)
              .toSet()
              .toList(),
        });
        widget.refresh();
        if (mounted) setState(() {});
      });
    }
    title.dispose();
    groups.dispose();
  }

  Future<void> _export() async {
    final targets = widget.model
        .entries('feeds')
        .values
        .map(
          (feed) => FeedTarget(
            title: feed.str('title'),
            url: feed.str('url'),
            groups: feed.strings('groups'),
          ),
        )
        .toList();
    final text = exportOpml(targets);
    final location = await getSaveLocation(
      suggestedName: 'tidetrace-subscriptions.opml',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'OPML', extensions: ['opml']),
      ],
    );
    if (!mounted) return;
    if (location == null) {
      await SharePlus.instance.share(
        ShareParams(text: text, subject: '潮迹订阅 OPML'),
      );
      return;
    }
    await perform(
      context,
      () => File(location.path).writeAsString(text),
      success: 'OPML 已导出',
    );
  }
}
