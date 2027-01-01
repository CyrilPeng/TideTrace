import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/edition.dart';
import '../core/reader.dart';
import '../core/values.dart';
import '../design/design.dart';
import '../design/widgets.dart';
import 'article.dart';
import 'catalog.dart';
import 'tiles.dart';

void openStory(BuildContext context, Story story) {
  context.push(
    '/reader/${Uri.encodeComponent(story.space)}/${Uri.encodeComponent(story.id)}',
  );
}

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  String _tab = 'picks';
  Story? _selected;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(readerProvider).refresh(automatic: true);
    });
  }

  void _open(Story story, bool wide) {
    if (wide) {
      setState(() => _selected = story);
    } else {
      openStory(context, story);
    }
  }

  @override
  Widget build(BuildContext context) {
    final model = ref.watch(readerProvider);
    final issue = model.issue;
    final feed = NewsFeed.select(model, _tab);
    final channels = <String, String>{
      'picks': '精选',
      'hot': '热榜',
      for (final channel in model.issue?.channels ?? const <Json>[])
        channel.str('id'): channel.str('title'),
    };
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 1100;
        final list = _HomeList(
          model: model,
          issue: issue,
          feed: feed,
          tab: _tab,
          channels: channels,
          selected: _selected?.key,
          onTab: (tab) => setState(() {
            _tab = tab;
            _selected = null;
          }),
          onOpen: (story) => _open(story, wide),
          onHold: _actions,
        );
        return Scaffold(
          appBar: AppBar(
            title: const Row(
              children: [TideMark(size: 32), SizedBox(width: 10), Text('潮迹')],
            ),
            actions: [
              IconButton(
                onPressed: () => context.push('/search'),
                icon: const Icon(Icons.search),
                tooltip: '搜索',
              ),
              IconButton(
                onPressed: () => context.push('/messages'),
                icon: Badge.count(
                  count: model.unreadMessages,
                  isLabelVisible: model.unreadMessages > 0,
                  child: const Icon(Icons.notifications_none),
                ),
                tooltip: '消息中心',
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: wide && _selected != null
              ? Row(
                  children: [
                    SizedBox(width: 440, child: list),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: ReaderScreen(
                        key: ValueKey(_selected!.key),
                        story: _selected!,
                        inline: true,
                        close: () => setState(() => _selected = null),
                      ),
                    ),
                  ],
                )
              : list,
        );
      },
    );
  }

  void _actions(Story story) {
    final model = ref.read(readerProvider);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                story.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(story.publisher),
            ),
            ActionRow(
              Icons.bookmark_border,
              model.has('saved', story.key) ? '取消收藏' : '收藏',
              () {
                Navigator.pop(context);
                perform(this.context, () => model.toggle('saved', story));
              },
            ),
            ActionRow(
              Icons.schedule_outlined,
              model.has('later', story.key) ? '移出稍后读' : '加入稍后读',
              () {
                Navigator.pop(context);
                perform(this.context, () => model.toggle('later', story));
              },
            ),
            if (story.isEvent || story.isDeal)
              ActionRow(
                Icons.star_border,
                model.has('following', story.key) ? '取消关注' : '关注变化',
                () {
                  Navigator.pop(context);
                  perform(this.context, () => model.toggle('following', story));
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _HomeList extends StatelessWidget {
  const _HomeList({
    required this.model,
    required this.issue,
    required this.feed,
    required this.tab,
    required this.channels,
    required this.selected,
    required this.onTab,
    required this.onOpen,
    required this.onHold,
  });
  final ReaderModel model;
  final Edition? issue;
  final NewsFeed feed;
  final String tab;
  final Map<String, String> channels;
  final String? selected;
  final ValueChanged<String> onTab;
  final ValueChanged<Story> onOpen;
  final ValueChanged<Story> onHold;

  @override
  Widget build(BuildContext context) {
    final failure = model.failure(model.primary);
    final banner = model.banner;
    return RefreshIndicator(
      onRefresh: () => model.refresh(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
        children: [
          if (model.demo)
            const HintBox(
              '当前是内置虚构样刊，用于体验完整阅读流程。所有人物、服务、额度和链接均为示例，不会发起领取或上报。',
              title: '离线样刊',
              icon: Icons.science_outlined,
            ),
          if (failure != null)
            HintBox(
              failure,
              title: '保留上一次可用内容',
              icon: Icons.cloud_off_outlined,
              warning: true,
              action: IconButton(
                onPressed: () => model.refresh(),
                icon: const Icon(Icons.refresh),
              ),
            ),
          if (banner != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: HintBox(
                banner.str('text'),
                title: banner.str('title'),
                icon: Icons.campaign_outlined,
                action: IconButton(
                  onPressed: () => model.put('dismissed', banner.str('id'), {
                    'at': stamp(model.now()),
                  }),
                  icon: const Icon(Icons.close),
                  tooltip: '关闭公告，消息中心仍可查看',
                ),
              ),
            ),
          const SizedBox(height: 12),
          ChoiceBar(values: channels, selected: tab, select: onTab),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  issue == null
                      ? '暂时没有内容'
                      : '第 ${issue!.sequence} 期 · ${localTime(issue!.manifest.generated)}',
                  style: context.type.bodySmall,
                ),
              ),
              if (model.loading(model.primary))
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          if (tab == 'hot')
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('统计最近 24 小时内经编辑确认的独立原始报道；转载不重复计数，样本不足不成榜。'),
            ),
          const SizedBox(height: 16),
          if (feed.lead != null) ...[
            FeatureStory(
              story: feed.lead!,
              open: () => onOpen(feed.lead!),
              selected: selected == feed.lead!.key,
            ),
            const SizedBox(height: 20),
          ],
          if (feed.stories.isEmpty)
            Blank(
              tab == 'hot' ? '当前没有可靠热榜' : '这一栏暂时没有内容',
              tab == 'hot'
                  ? '未达到独立出处与时间窗口要求时，潮迹不会用推荐或点击量填充排名。'
                  : '可以刷新或切换其他栏目。已撤回内容不会重新出现。',
              icon: tab == 'hot' ? Icons.query_stats : Icons.inbox_outlined,
            )
          else
            StoryGroup(
              items: feed.stories,
              model: model,
              open: onOpen,
              onHold: onHold,
              selection: selected,
              ranking: feed.ranking,
            ),
          if (issue != null && feed.ordered.isNotEmpty) ...[
            const SizedBox(height: 30),
            const Center(
              child: Label('本期读完', icon: Icons.check_circle_outline),
            ),
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                onPressed: () => context.push('/archives'),
                child: const Text('查看往期与本地存档'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
