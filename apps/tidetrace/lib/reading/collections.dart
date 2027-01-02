import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/edition.dart';
import '../core/reader.dart';
import '../core/values.dart';
import '../design/widgets.dart';
import 'article.dart';
import 'home.dart';
import 'tiles.dart';

class CollectionsScreen extends ConsumerWidget {
  const CollectionsScreen({super.key, required this.bucket});
  final String bucket;

  Future<Map<String, Json>> _rows(ReaderModel model) async {
    final rows = await model.store.list(bucket);
    for (final entry in rows.entries) {
      if (entry.value.record('card').str('kind') != 'deal') continue;
      final story = Story.restore(entry.value);
      if (model.published(story) == null) {
        final cached = await model.lookup(entry.key);
        if (cached != null) rows[entry.key] = cached.metadata.toJson();
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(readerProvider);
    final title = readerCollections[bucket] ?? '我的内容';
    return Screen(
      title: title,
      width: 860,
      actions: [
        if (bucket == 'history' && model.entries(bucket).isNotEmpty)
          IconButton(
            onPressed: () async {
              if (await confirm(
                context,
                title: '清空阅读历史？',
                body: '只删除历史记录，不影响收藏、稍后读和离线内容。',
                accept: '清空',
                destructive: true,
              )) {
                if (!context.mounted) return;
                await perform(context, () => model.clear(bucket));
              }
            },
            icon: const Icon(Icons.delete_outline),
            tooltip: '清空历史',
          ),
      ],
      child: FutureBuilder<Map<String, Json>>(
        future: _rows(model),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Blank('暂时无法读取', '请稍后重试。');
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final withdrawn = <String, String>{};
          final stories = <Story>[];
          for (final entry in snapshot.data!.entries) {
            final key = entry.key;
            if (!model.has(bucket, key)) continue;
            final row = entry.value;
            if (model.gone(key) || row.flag('gone')) {
              if (bucket == 'saved') {
                withdrawn[key] =
                    model.record('saved', key)?.str('reason') ??
                    row.str('reason');
              }
            } else if (row['card'] is Json) {
              final story = Story.restore(row);
              stories.add(
                story.isDeal ? model.published(story) ?? story : story,
              );
            }
          }
          if (stories.isEmpty && withdrawn.isEmpty) {
            return Blank('这里还没有内容', switch (bucket) {
              'saved' => '阅读时点击收藏，之后可从这里继续。',
              'later' => '把想读的文章加入稍后读，和主动离线保存保持独立。',
              'offline' => '只有来源允许且你主动保存的文章才会出现在这里。',
              'following' => '关注事件或福利后，在这里集中查看变化。',
              'claims' => '领取后手动标记，记录只属于你。',
              _ => '成功打开详情后才记录阅读历史，快速滚动不会标为已读。',
            }, icon: Icons.bookmarks_outlined);
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (stories.isNotEmpty)
                StoryGroup(
                  items: stories,
                  model: model,
                  open: (story) {
                    if (bucket == 'offline') {
                      openPage(
                        context,
                        ReaderScreen(story: story, offline: true),
                      );
                    } else {
                      openStory(context, story);
                    }
                  },
                  showArt: false,
                ),
              for (final entry in withdrawn.entries)
                ListTile(
                  key: ValueKey(entry.key),
                  leading: const Icon(Icons.unpublished_outlined),
                  title: const Text('内容已撤回'),
                  subtitle: Text(
                    entry.value.isEmpty ? '来源已撤回此内容' : entry.value,
                  ),
                  trailing: IconButton(
                    tooltip: '取消收藏',
                    icon: const Icon(Icons.bookmark_remove_outlined),
                    onPressed: () => perform(
                      context,
                      () => model.put('saved', entry.key, null),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
