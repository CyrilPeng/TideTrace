import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/reader.dart';
import '../design/design.dart';
import '../design/widgets.dart';
import 'home.dart';
import 'tiles.dart';

class DiscoverScreen extends ConsumerWidget {
  const DiscoverScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(readerProvider);
    final events = model.visible.where((story) => story.isEvent).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('发现')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('不止于信息流', style: context.design.headline(26)),
          const SizedBox(height: 6),
          const Text('把前因后果串起来，也把阅读工具握在自己手里。'),
          const SizedBox(height: 20),
          Surface(
            fill: context.colors.primaryContainer,
            padding: const EdgeInsets.all(20),
            onTap: () => context.push('/workshop'),
            child: Row(
              children: [
                const Icon(Icons.auto_awesome, size: 36),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '用一句话，创造属于你的阅读体验',
                        style: context.type.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text('潮迹工坊 · 离线编辑也可用，个人 AI 由你接入'),
                    ],
                  ),
                ),
                const Icon(Icons.arrow_forward),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _Entry(
                  icon: Icons.extension_outlined,
                  title: '功能插件',
                  subtitle: '审核市场与本地开发',
                  onTap: () => context.push('/plugins'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _Entry(
                  icon: Icons.palette_outlined,
                  title: '五套主题',
                  subtitle: '离线切换，保留阅读状态',
                  onTap: () => context.push('/appearance'),
                ),
              ),
            ],
          ),
          Section(
            '事件阅读器',
            caption: '不用自己到处搜索前情提要。',
            trailing: events.isEmpty ? null : Text('${events.length} 个追踪中'),
          ),
          if (events.isEmpty)
            const Blank('暂时没有事件', '有前情、证据和实质更新的事件会出现在这里。', icon: Icons.timeline)
          else
            StoryGroup(
              items: events,
              model: model,
              open: (story) => openStory(context, story),
            ),
          const Section('开放边界'),
          Surface(
            child: Column(
              children: [
                ActionRow(
                  Icons.dns_outlined,
                  '接入自建服务',
                  () => context.push('/providers'),
                  subtitle: '公开协议，独立身份，无官方账号',
                ),
                ActionRow(
                  Icons.hub_outlined,
                  '第三方扩展源',
                  () => context.push('/extension-sources'),
                  subtitle: '仅从用户主动添加的源仓库安装',
                ),
                ActionRow(
                  Icons.code,
                  '开发者与 SDK',
                  () => openWebsite(
                    context,
                    'https://github.com/KnowAndShare-Dev/TideTrace',
                  ),
                  subtitle: 'Source SDK、Plugin SDK、合成调试与公开文档',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Surface(
    border: true,
    padding: const EdgeInsets.all(16),
    onTap: onTap,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: context.colors.primary),
        const SizedBox(height: 18),
        Text(
          title,
          style: context.type.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(subtitle, style: context.type.bodySmall),
      ],
    ),
  );
}
