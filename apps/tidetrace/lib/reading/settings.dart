import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/config.dart';
import '../core/reader.dart';
import '../core/store.dart';
import '../core/values.dart';
import '../design/design.dart';
import '../design/widgets.dart';
import 'home.dart';
import 'tiles.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(readerProvider);
    final settings = model.settings;
    return Screen(
      title: '设置',
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Section('阅读与联网'),
          Surface(
            child: Column(
              children: [
                ActionRow(
                  Icons.palette_outlined,
                  '外观与排版',
                  () => context.push('/appearance'),
                  subtitle: '五套内置主题、明暗、密度与正文',
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.rss_feed),
                  title: const Text('以私人订阅启动'),
                  subtitle: const Text('启动页只显示你自己选择的来源'),
                  value: model.startPrivate,
                  onChanged: (value) => model.configure({
                    'start': value ? 'subscriptions' : 'home',
                  }),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.sync),
                  title: const Text('自动刷新官方频道'),
                  subtitle: const Text('关闭后，冷启动不会请求官方服务；手动刷新仍然可用'),
                  value: model.autoRefresh,
                  onChanged: (value) => model.configure({'refresh': value}),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.history),
                  title: const Text('记录阅读历史'),
                  subtitle: const Text('关闭只影响之后的历史，不删除已有记录'),
                  value: settings.flag('history', true),
                  onChanged: (value) => model.configure({'history': value}),
                ),
              ],
            ),
          ),
          const Section('隐私与数据'),
          Surface(
            child: Column(
              children: [
                ActionRow(
                  Icons.cloud_outlined,
                  '备份与 WebDAV',
                  () => context.push('/sync'),
                  subtitle: '同步订阅与收藏；凭据不进入备份',
                ),
                ActionRow(
                  Icons.dns_outlined,
                  '自建服务',
                  () => context.push('/providers'),
                  subtitle: '仅凭公开协议接入，独立于官方身份',
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.insights_outlined),
                  title: const Text('分享匿名使用统计'),
                  subtitle: const Text('默认关闭。不包含搜索词、私人订阅、收藏、正文或设备标识'),
                  value: settings.flag('analytics'),
                  onChanged: (value) async {
                    if (!value) {
                      final pending = await model.store.list('metricsQueue');
                      await model.write([
                        for (final id in pending.keys)
                          Mutation.remove('metricsQueue', id),
                      ]);
                      await model.configure({'analytics': false});
                      return;
                    }
                    if (await confirm(
                      context,
                      title: '开启匿名统计？',
                      body:
                          '只按日期和公开功能计数，例如主题预览次数。接收方：${model.config.feedback?.origin ?? '当前未配置，因此只在本机排队，不会上传'}。\n\n随时可以关闭，关闭会清除本机待发数据。',
                      accept: '同意并开启',
                    )) {
                      await model.configure({'analytics': true});
                    }
                  },
                ),
              ],
            ),
          ),
          const Section('关于'),
          Surface(
            child: ActionRow(
              Icons.info_outline,
              '关于潮迹与开源许可',
              () => context.push('/about'),
              subtitle: 'TideTrace · GPL-3.0-only · 无强制账号',
            ),
          ),
        ],
      ),
    );
  }
}

class AppearanceScreen extends ConsumerWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(readerProvider);
    final settings = model.settings;
    final current = TideStyle.from(settings.str('style'));
    final brightness = settings.str('brightness', 'system');
    final fontSize = settings.decimal('fontSize', 17);
    final lineHeight = settings.decimal('lineHeight', 1.85);
    return Screen(
      title: '外观与排版',
      width: 900,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Section('内置主题', caption: '无需插件、无需联网。切换不会丢失当前阅读状态。'),
          for (final style in TideStyle.values) ...[
            _ThemeChoice(
              style: style,
              selected: current == style,
              onTap: () => model.configure({'style': style.name}),
            ),
            const SizedBox(height: 10),
          ],
          const Section('明暗与密度'),
          Surface(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: 'system',
                      icon: Icon(Icons.brightness_auto),
                      label: Text('跟随系统'),
                    ),
                    ButtonSegment(
                      value: 'light',
                      icon: Icon(Icons.light_mode),
                      label: Text('浅色'),
                    ),
                    ButtonSegment(
                      value: 'dark',
                      icon: Icon(Icons.dark_mode),
                      label: Text('深色'),
                    ),
                  ],
                  selected: {brightness},
                  onSelectionChanged: (selection) =>
                      model.configure({'brightness': selection.first}),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('紧凑布局'),
                  subtitle: const Text('减少留白，保留完整标题与来源'),
                  value: settings.flag('compact'),
                  onChanged: (value) => model.configure({'compact': value}),
                ),
              ],
            ),
          ),
          const Section('正文排版'),
          Surface(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('字号 ${fontSize.round()}', style: context.type.titleSmall),
                Slider(
                  value: fontSize,
                  min: 14,
                  max: 26,
                  divisions: 12,
                  label: fontSize.round().toString(),
                  onChanged: (value) => model.configure({'fontSize': value}),
                ),
                Text(
                  '行距 ${lineHeight.toStringAsFixed(2)}',
                  style: context.type.titleSmall,
                ),
                Slider(
                  value: lineHeight,
                  min: 1.4,
                  max: 2.3,
                  divisions: 9,
                  label: lineHeight.toStringAsFixed(2),
                  onChanged: (value) => model.configure({'lineHeight': value}),
                ),
                const SizedBox(height: 12),
                Text(
                  '看见热点，读懂脉络。\n重要的条件不折叠，来源和时间始终清楚。',
                  style: context.type.bodyLarge?.copyWith(
                    fontSize: fontSize,
                    height: lineHeight,
                    color: context.design.ink,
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

class _ThemeChoice extends StatelessWidget {
  const _ThemeChoice({
    required this.style,
    required this.selected,
    required this.onTap,
  });
  final TideStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final preview = themeFor(style, Brightness.light);
    return Material(
      color: preview.scaffoldBackgroundColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(style.radius),
        side: BorderSide(
          color: selected
              ? preview.colorScheme.primary
              : context.colors.outlineVariant,
          width: selected ? 2 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(style.radius),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: preview.colorScheme.primary,
                  borderRadius: BorderRadius.circular(style.radius),
                ),
                child: const Icon(Icons.waves, color: Colors.white),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      style.label,
                      style: preview.textTheme.titleMedium?.copyWith(
                        color: preview.colorScheme.onSurface,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      style.subtitle,
                      style: preview.textTheme.bodySmall?.copyWith(
                        color: preview.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                Icon(Icons.check_circle, color: preview.colorScheme.primary),
            ],
          ),
        ),
      ),
    );
  }
}

class ProvidersScreen extends ConsumerWidget {
  const ProvidersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(readerProvider);
    final providers = model.entries('providers').entries.toList();
    return Screen(
      title: '自建服务',
      actions: [
        IconButton(
          onPressed: () => _add(context, model),
          icon: const Icon(Icons.add),
          tooltip: '接入服务',
        ),
      ],
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const HintBox(
            '自建空间与官方频道使用不同的数据域。添加、刷新、撤回或移除自建服务，不会修改官方条目。本地测试可使用环回 HTTP。',
          ),
          const SizedBox(height: 16),
          if (providers.isEmpty)
            const Blank(
              '只凭公开协议接入',
              '输入兼容服务的根地址，例如 https://news.example.com。客户端会读取 /v1/manifest.json，无需官方账号。',
              icon: Icons.dns_outlined,
            ),
          for (final provider in providers)
            Surface(
              border: true,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.dns_outlined),
                    title: Text(provider.value.str('title', '我的自建服务')),
                    subtitle: Text(provider.value.str('origin')),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _remove(context, model, provider.key),
                      tooltip: '移除自建空间',
                    ),
                    onTap: () => openPage(
                      context,
                      _ProviderStories(model: model, space: provider.key),
                    ),
                  ),
                  OverflowBar(
                    children: [
                      TextButton.icon(
                        onPressed: () => perform(
                          context,
                          () => model.refresh(space: provider.key),
                        ),
                        icon: const Icon(Icons.refresh),
                        label: const Text('刷新此服务'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _add(BuildContext context, ReaderModel model) async {
    final address = TextEditingController();
    final title = TextEditingController();
    final accepted =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('接入兼容服务'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: address,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: '服务根地址',
                    hintText: 'https://news.example.com',
                  ),
                ),
                TextField(
                  controller: title,
                  decoration: const InputDecoration(labelText: '显示名称（可选）'),
                ),
                const SizedBox(height: 12),
                const Text('只接受不含账号、查询参数或子路径的根地址。服务端返回的内容身份不会提升为官方。'),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('连接'),
              ),
            ],
          ),
        ) ??
        false;
    if (accepted && context.mounted) {
      await perform(context, () async {
        final origin = serverOrigin(address.text, local: true);
        final id = 'self-${stableId(origin.toString())}';
        await model.put('providers', id, {
          'origin': origin.toString(),
          'title': title.text.trim().isEmpty ? origin.host : title.text.trim(),
        });
        await model.refresh(space: id);
      }, success: '自建服务已保存；若刷新失败，可稍后重试');
    }
    address.dispose();
    title.dispose();
  }

  Future<void> _remove(
    BuildContext context,
    ReaderModel model,
    String id,
  ) async {
    if (!await confirm(
      context,
      title: '移除此自建空间？',
      body: '只移除本机连接，不删除服务器内容，也不会影响官方频道。',
      accept: '移除',
      destructive: true,
    )) {
      return;
    }
    if (!context.mounted) return;
    await perform(context, () => model.put('providers', id, null));
  }
}

class _ProviderStories extends StatelessWidget {
  const _ProviderStories({required this.model, required this.space});
  final ReaderModel model;
  final String space;

  @override
  Widget build(BuildContext context) {
    final edition = model.edition(space);
    return Screen(
      title: model.record('providers', space)?.str('title', '自建服务') ?? '自建服务',
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (model.failure(space) != null)
            HintBox(model.failure(space)!, warning: true),
          if (edition == null)
            Blank(
              '还没有可用快照',
              '连接成功后，这一空间的精选会显示在这里。',
              action: FilledButton(
                onPressed: () => model.refresh(space: space),
                child: const Text('刷新'),
              ),
            )
          else
            StoryGroup(
              items: edition.stories,
              model: model,
              open: (story) => openStory(context, story),
            ),
        ],
      ),
    );
  }
}

class AboutScreen extends ConsumerWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(readerProvider);
    return Screen(
      title: '关于潮迹',
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 20),
          const TideMark(size: 72),
          const SizedBox(height: 20),
          Text('潮迹 · TideTrace', style: context.design.headline(28)),
          const SizedBox(height: 8),
          const Text('看见热点，读懂脉络。\n让信息自由流动，让声音被听见。'),
          const SizedBox(height: 24),
          const HintBox(
            '当前运行的是开发候选客户端。内容来源、演示身份和连接状态以各页面标识为准；构建成功不等于正式发布或真机验收。',
          ),
          const Section('你的选择权'),
          const Text(
            '无需账号即可阅读和订阅。官方频道、私人订阅、自建服务与第三方源彼此隔离。同步使用你自己的 WebDAV，个人模型使用自己的密钥。',
          ),
          const Section('开源与许可'),
          const Text(
            '客户端采用 GNU GPL v3（GPL-3.0-only）。修改和分发衍生客户端时须提供对应源码并遵守许可。品牌、报道和第三方内容仍受各自授权约束。',
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: () =>
                openWebsite(context, 'https://github.com/CyrilPeng/TideTrace'),
            icon: const Icon(Icons.code),
            label: const Text('查看源代码与开发文档'),
          ),
          const SizedBox(height: 12),
          Text(
            model.demo ? '当前内容：内置虚构样刊' : '当前内容：已配置兼容服务',
            style: context.type.bodySmall,
          ),
        ],
      ),
    );
  }
}
