import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/edition.dart';
import '../core/reader.dart';
import '../design/widgets.dart';
import 'home.dart';
import 'tiles.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _controller = TextEditingController();
  String _query = '';
  String _space = 'all';

  Future<List<Story>> _search(ReaderModel model) async {
    if (_query.trim().isEmpty) return [];
    final keys = await model.store.find(
      _query,
      space: _space == 'official' ? model.primary : null,
      limit: 200,
    );
    final stories = <Story>[];
    for (final key in keys) {
      if (_space == 'subscriptions' &&
          !key.startsWith('feed-') &&
          !key.startsWith('source-')) {
        continue;
      }
      if (_space == 'official' && !key.startsWith('${model.primary}:')) {
        continue;
      }
      final story = await model.lookup(key);
      if (story != null) stories.add(story);
    }
    return stories;
  }

  @override
  Widget build(BuildContext context) {
    final model = ref.watch(readerProvider);
    return Screen(
      title: '本地搜索',
      width: 860,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: _controller,
              autofocus: true,
              onSubmitted: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                hintText: '搜索标题、摘要和已缓存正文',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  onPressed: () {
                    _controller.clear();
                    setState(() => _query = '');
                  },
                  icon: const Icon(Icons.clear),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ChoiceBar(
              values: const {
                'all': '全部本地内容',
                'official': '官方 / 自建',
                'subscriptions': '私人订阅',
              },
              selected: _space,
              select: (space) => setState(() => _space = space),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: FutureBuilder<List<Story>>(
              future: _search(model),
              builder: (context, snapshot) {
                if (_query.trim().isEmpty) {
                  return const Blank(
                    '只搜索这台设备',
                    '不会上传搜索词，也不会自动查询远端。尚未缓存的全文只按标题、摘要和来源检索。',
                    icon: Icons.manage_search,
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.data!.isEmpty) {
                  return Blank('没有找到相关内容', '可换一个关键词或切换搜索范围。没有结果时不会自动改查远端。');
                }
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(
                      '${snapshot.data!.length} 条本地结果',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    StoryGroup(
                      items: snapshot.data!,
                      model: model,
                      open: (story) => openStory(context, story),
                      showArt: false,
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
