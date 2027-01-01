import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/reader.dart';
import '../design/design.dart';
import '../design/widgets.dart';

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(readerProvider);
    final items = [
      ('saved', '收藏', Icons.bookmark_border),
      ('later', '稍后读', Icons.schedule_outlined),
      ('history', '阅读历史', Icons.history),
      ('offline', '离线阅读', Icons.download_for_offline_outlined),
      ('following', '我的关注', Icons.star_border),
      ('claims', '已领取', Icons.check_circle_outline),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('我的')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Surface(
            fill: context.colors.primaryContainer,
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                const TideMark(size: 50),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '你的阅读，先属于你',
                        style: context.type.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 5),
                      const Text('无需账号 · 本地保存 · 自选同步'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Section('内容与状态'),
          GridView.count(
            crossAxisCount: MediaQuery.sizeOf(context).width > 600 ? 3 : 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 2.2,
            children: [
              for (final item in items)
                Surface(
                  border: true,
                  onTap: () => context.push('/collections/${item.$1}'),
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Icon(item.$3, color: context.colors.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(item.$2, style: context.type.titleSmall),
                            Text(
                              '${model.entries(item.$1).length}',
                              style: context.type.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const Section('偏好与工具'),
          Surface(
            child: Column(
              children: [
                ActionRow(
                  Icons.palette_outlined,
                  '外观与排版',
                  () => context.push('/appearance'),
                  subtitle: 'Material 3、Apple、极简、杂志与信息工具',
                ),
                ActionRow(
                  Icons.tune,
                  '启动、联网与隐私',
                  () => context.push('/settings'),
                ),
                ActionRow(
                  Icons.cloud_outlined,
                  '备份与 WebDAV',
                  () => context.push('/sync'),
                  subtitle: '合并预览，删除不复活，凭据留在本机',
                ),
                ActionRow(
                  Icons.api,
                  '个人 AI 服务',
                  () => context.push('/ai-settings'),
                  subtitle: '自备 API 或本地模型，不会自动发送内容',
                ),
                ActionRow(
                  Icons.info_outline,
                  '关于潮迹',
                  () => context.push('/about'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
