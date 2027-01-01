import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/edition.dart';
import '../core/reader.dart';
import '../core/values.dart';
import '../design/widgets.dart';
import 'home.dart';
import 'tiles.dart';

class ArchivesScreen extends ConsumerWidget {
  const ArchivesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(readerProvider);
    return Screen(
      title: '往期与本地存档',
      child: FutureBuilder<Map<String, Json>>(
        future: model.store.list('archive/${model.primary}'),
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final entries = snapshot.data!.entries.toList()
            ..sort((left, right) => right.key.compareTo(left.key));
          if (entries.isEmpty) {
            return const Blank(
              '暂时没有往期存档',
              '收到新一期后，上一期会自动保存在本机，最多保留十期。撤回记录仍会优先生效。',
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              for (final entry in entries)
                Surface(
                  border: true,
                  child: ListTile(
                    leading: const Icon(Icons.history),
                    title: Text(entry.value.record('home').str('edition_id')),
                    subtitle: Text(
                      '第 ${entry.key} 期 · ${entry.value.record('home').objects('items').length} 条可见内容',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => openPage(
                      context,
                      _ArchiveIssue(model: model, data: entry.value),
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

class _ArchiveIssue extends StatelessWidget {
  const _ArchiveIssue({required this.model, required this.data});
  final ReaderModel model;
  final Json data;

  @override
  Widget build(BuildContext context) {
    try {
      final issue = Edition.parse(
        data,
        space: model.primary,
        origin: model.originFor(model.primary),
        knownRemoved: model.entries('gone/${model.primary}').keys.toSet(),
      );
      return Screen(
        title: issue.home.str('edition_id'),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            HintBox(
              '本地保存的第 ${issue.sequence} 期，生成于 ${localTime(issue.manifest.generated)}。',
            ),
            const SizedBox(height: 12),
            StoryGroup(
              items: issue.stories,
              model: model,
              open: (story) => openStory(context, story),
            ),
          ],
        ),
      );
    } on FormatException {
      return const Screen(
        title: '往期存档',
        child: Blank('这份存档暂时无法读取', '格式不兼容或已损坏。当前内容和个人收藏不受影响。'),
      );
    }
  }
}
