import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/edition.dart';
import '../core/reader.dart';
import '../core/values.dart';
import '../design/widgets.dart';
import 'home.dart';
import 'tiles.dart';

class CollectionsScreen extends ConsumerWidget {
  const CollectionsScreen({super.key, required this.bucket});
  final String bucket;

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
      child: FutureBuilder<List<Json>>(
        future: model.store.list(bucket).then((rows) => rows.values.toList()),
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final rows = snapshot.data!;
          final stories = <Story>[];
          for (final row in rows) {
            if (row['card'] is Json) stories.add(Story.restore(row));
          }
          if (stories.isEmpty) {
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
    );
  }
}
