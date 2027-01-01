import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/reader.dart';
import '../core/store.dart';
import '../core/values.dart';
import '../design/widgets.dart';
import 'home.dart';

class MessagesScreen extends ConsumerStatefulWidget {
  const MessagesScreen({super.key});

  @override
  ConsumerState<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends ConsumerState<MessagesScreen> {
  String _category = 'all';

  @override
  Widget build(BuildContext context) {
    final model = ref.watch(readerProvider);
    final messages = model.messages
        .where(
          (entry) => _category == 'all' || entry.str('category') == _category,
        )
        .toList();
    return Screen(
      title: '消息中心',
      actions: [
        TextButton(
          onPressed: messages.isEmpty
              ? null
              : () => model.write([
                  for (final entry in messages)
                    Mutation('readMessages', entry.str('id'), {
                      'at': stamp(model.now()),
                    }),
                ]),
          child: const Text('全部已读'),
        ),
      ],
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ChoiceBar(
            values: const {
              'all': '全部',
              'announcement': '公告',
              'founder': '创始人动态',
              'update': '产品更新',
            },
            selected: _category,
            select: (category) => setState(() => _category = category),
          ),
          const SizedBox(height: 12),
          const HintBox('站内消息不等于系统推送。分类静音、角标和一键已读互不影响；公告关闭后仍保留在这里。'),
          const SizedBox(height: 12),
          if (messages.isEmpty) const Blank('暂时没有消息', '新公告或更新会在有效期内出现在这里。'),
          for (final entry in messages)
            Surface(
              border: true,
              child: Column(
                children: [
                  ListTile(
                    leading: Icon(switch (entry.str('category')) {
                      'founder' => Icons.person_outline,
                      'update' => Icons.system_update_alt,
                      _ => Icons.campaign_outlined,
                    }),
                    title: Text(entry.str('title')),
                    subtitle: Text(
                      '${entry.str('text')}\n${localTime(entry.time('starts_at'), year: true)}',
                    ),
                    trailing: model.has('readMessages', entry.str('id'))
                        ? const Icon(Icons.done)
                        : const Icon(Icons.circle, size: 9),
                    onTap: () async {
                      await model.put('readMessages', entry.str('id'), {
                        'at': stamp(model.now()),
                      });
                      final id = entry.str('item_id');
                      if (id.isNotEmpty && context.mounted) {
                        final story = await model.lookup(
                          '${model.primary}:$id',
                        );
                        if (story != null && context.mounted) {
                          openStory(context, story);
                        }
                      }
                    },
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () {
                        final muted = model.settings.strings('muted').toSet();
                        final category = entry.str('category');
                        muted.contains(category)
                            ? muted.remove(category)
                            : muted.add(category);
                        model.configure({'muted': muted.toList()});
                      },
                      icon: const Icon(
                        Icons.notifications_off_outlined,
                        size: 18,
                      ),
                      label: Text(
                        model.settings
                                .strings('muted')
                                .contains(entry.str('category'))
                            ? '恢复角标'
                            : '此类静音',
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
