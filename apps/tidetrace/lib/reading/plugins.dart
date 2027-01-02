import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/design.dart';
import '../design/widgets.dart';
import '../extensions/extension_controller.dart';
import '../extensions/plugin_sdk.dart';

class PluginsScreen extends ConsumerWidget {
  const PluginsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final extensions = ref.watch(extensionProvider);
    final testEntries = extensions.host.listingsFor('test');
    final productionEntries = extensions.host.listingsFor('production');
    return Screen(
      title: '功能插件',
      width: 900,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          HintBox(
            extensions.hasProductionMarket
                ? '正式市场只读取构建时固定的官方 HTTPS 地址，并核对制品摘要与公开审核记录；当前不提供签名验证。测试频道不代表正式上架。'
                : '在线安装只来自可信官方市场。测试频道内均为合成示例与模拟审批，不代表正式上架；内容源不能作为功能插件安装。',
            title: '审核绑定具体制品',
          ),
          Surface(
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.storefront_outlined),
                  title: const Text('启用测试市场'),
                  subtitle: Text(
                    extensions.market == null
                        ? '读取随包的公开测试索引，不发起网络请求'
                        : '从编译时指定的可信市场读取索引',
                  ),
                  value: extensions.testMarket,
                  onChanged: (value) =>
                      perform(context, () => extensions.setTestMarket(value)),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.code),
                  title: const Text('开发者模式'),
                  subtitle: const Text('仅允许本地目录或 ZIP，自用插件明确标记为未审核'),
                  value: extensions.developerMode,
                  onChanged: (value) => perform(
                    context,
                    () => extensions.setDeveloperMode(value),
                  ),
                ),
              ],
            ),
          ),
          Section(
            '已安装',
            caption: '${extensions.host.installed.length} 项 · 本地与市场授权互不信任',
          ),
          if (extensions.host.installed.isEmpty)
            const Blank('还没有安装插件', '内置五套主题无需插件即可使用。你可以浏览测试市场，或在开发者模式中加载自己的作品。'),
          for (final plugin in extensions.host.installed)
            _InstalledTile(plugin: plugin),
          if (extensions.hasProductionMarket) ...[
            Section(
              '官方市场',
              trailing: Text(
                '索引修订 ${extensions.host.revisionFor('production')}',
              ),
            ),
            if (!extensions.host.availableFor('production'))
              Blank(
                '正式市场暂不可用',
                '保留已验证的安全版本，暂停安装和更新。',
                action: FilledButton(
                  onPressed: () => perform(
                    context,
                    () => extensions.refresh(channel: 'production'),
                  ),
                  child: const Text('重试'),
                ),
              )
            else if (productionEntries.isEmpty)
              const Blank('暂无正式插件', '候选仍在等待维护者审批；测试条目和本地作品不会自动转为正式插件。')
            else
              for (final entry in productionEntries) _MarketTile(entry: entry),
          ],
          Section(
            '测试市场',
            trailing: extensions.testMarket
                ? Text('索引修订 ${extensions.host.revision}')
                : null,
          ),
          if (!extensions.testMarket)
            const Blank('市场已关闭', '开启后才读取测试索引。关闭不会删除已经安装的本地插件。')
          else if (!extensions.host.available)
            Blank(
              '市场暂不可用',
              '保留已验证的安全版本，暂停安装和更新。',
              action: FilledButton(
                onPressed: () => perform(context, extensions.refresh),
                child: const Text('重试'),
              ),
            )
          else
            for (final entry in testEntries) _MarketTile(entry: entry),
          const SizedBox(height: 16),
          if (extensions.developerMode) ...[
            const Section('本地开发', caption: '不会自动在线更新，也不会获得官方审核标识。'),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () => _localFile(context, ref),
                  icon: const Icon(Icons.upload_file),
                  label: const Text('加载 JSON / ZIP'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _localDirectory(context, ref),
                  icon: const Icon(Icons.folder_open),
                  label: const Text('加载项目目录'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 20),
          TextButton.icon(
            onPressed: () => openWebsite(
              context,
              'https://github.com/KnowAndShare-Dev/TideTrace-Plugins',
            ),
            icon: const Icon(Icons.menu_book_outlined),
            label: const Text('查看 Plugin SDK 与投稿指南'),
          ),
        ],
      ),
    );
  }

  static Future<void> _install(
    BuildContext context,
    WidgetRef ref,
    MarketEntry entry, {
    bool rollback = false,
  }) async {
    await perform(context, () async {
      final plan = await ref
          .read(extensionProvider)
          .prepareEntry(entry, rollback: rollback);
      if (context.mounted) await _consent(context, ref, plan);
    });
  }

  static Future<void> _localFile(BuildContext context, WidgetRef ref) async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: '潮迹插件', extensions: ['json', 'zip']),
      ],
    );
    if (file == null || !context.mounted) return;
    await perform(context, () async {
      final bytes = await file.readAsBytes();
      final host = ref.read(extensionProvider).host;
      final plan = file.path.toLowerCase().endsWith('.zip')
          ? host.importZip(bytes)
          : host.prepareLocal(PluginProject.parse(bytes));
      if (context.mounted) await _consent(context, ref, plan);
    });
  }

  static Future<void> _localDirectory(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final path = await getDirectoryPath();
    if (path == null || !context.mounted) return;
    await perform(context, () async {
      final plan = await ref.read(extensionProvider).host.loadLocal(path);
      if (context.mounted) await _consent(context, ref, plan);
    });
  }

  static Future<void> _consent(
    BuildContext context,
    WidgetRef ref,
    PluginPlan plan,
  ) async {
    final allowed = <String>{};
    final accepted =
        await showDialog<bool>(
          context: context,
          builder: (context) => StatefulBuilder(
            builder: (context, setDialog) => AlertDialog(
              scrollable: true,
              title: Text(
                '${plan.local
                    ? '加载本地插件'
                    : plan.channel == 'production'
                    ? '安装官方插件'
                    : '安装测试插件'} · ${plan.project.manifest.name}',
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${plan.project.manifest.id} · ${plan.project.manifest.version}\n${plan.project.manifest.author} · ${plan.project.manifest.license}',
                  ),
                  const SizedBox(height: 12),
                  Text(plan.project.manifest.description),
                  if (plan.review != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      '审核修订 ${plan.review!.revision} · ${plan.review!.actor}\n${plan.review!.evidence}',
                      style: context.type.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 12),
                  Text('本次新增权限', style: context.type.titleSmall),
                  if (plan.added.isEmpty) const Text('无新增权限。仍需你确认本次操作。'),
                  for (final permission in plan.added)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(permission),
                      subtitle: const Text('只在使用对应功能时由宿主提供'),
                      value: allowed.contains(permission),
                      onChanged: (value) => setDialog(
                        () => value == true
                            ? allowed.add(permission)
                            : allowed.remove(permission),
                      ),
                    ),
                  if (plan.removed.isNotEmpty)
                    Text('将收回：${plan.removed.join('、')}'),
                  const SizedBox(height: 8),
                  Text(
                    '制品 SHA-256\n${plan.project.digest}',
                    style: context.type.bodySmall,
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: allowed.length == plan.added.length
                      ? () => Navigator.pop(context, true)
                      : null,
                  child: const Text('确认'),
                ),
              ],
            ),
          ),
        ) ??
        false;
    if (accepted && context.mounted) {
      await perform(
        context,
        () => ref.read(extensionProvider).install(plan, allowed),
        success: '插件已保存，授权可随时撤销',
      );
    }
  }
}

class _MarketTile extends ConsumerWidget {
  const _MarketTile({required this.entry});
  final MarketEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final extensions = ref.watch(extensionProvider);
    final manifest = entry.manifest;
    final candidates = extensions.host.candidates(
      manifest.id,
      channel: entry.channel,
    );
    final installed = extensions.host.installed
        .where((plugin) => plugin.key == '${entry.channel}:${manifest.id}')
        .firstOrNull;
    final reason = extensions.host.incompatibility(manifest);
    return Surface(
      border: true,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  manifest.kind == 'theme'
                      ? Icons.palette_outlined
                      : Icons.share_outlined,
                  color: context.colors.primary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        manifest.name,
                        style: context.type.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${manifest.author} · ${manifest.kind == 'theme' ? '主题' : '分享工具'}',
                        style: context.type.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (entry.withdrawn) const Label('已撤回', icon: Icons.block),
              ],
            ),
            const SizedBox(height: 10),
            Text(manifest.description),
            const SizedBox(height: 8),
            Text(
              '${manifest.version} · ${manifest.license}\n权限：${manifest.permissions.join('、')}',
              style: context.type.bodySmall,
            ),
            if (entry.reason.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(entry.reason),
              ),
            if (reason != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  reason,
                  style: TextStyle(color: context.colors.error),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonal(
                onPressed: candidates.isEmpty || entry.withdrawn
                    ? null
                    : () => PluginsScreen._install(
                        context,
                        ref,
                        candidates.first,
                      ),
                child: Text(installed == null ? '核对并安装' : '检查升级'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InstalledTile extends ConsumerWidget {
  const _InstalledTile({required this.plugin});
  final InstalledPlugin plugin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final extensions = ref.watch(extensionProvider);
    final manifest = plugin.manifest;
    final fallback = extensions.host.availableFor(plugin.channel)
        ? extensions.host
              .candidates(manifest.id, channel: plugin.channel, rollback: true)
              .firstOrNull
        : null;
    return Surface(
      border: true,
      child: Column(
        children: [
          ListTile(
            leading: Icon(
              manifest.kind == 'theme'
                  ? Icons.palette_outlined
                  : Icons.share_outlined,
            ),
            title: Text(manifest.name),
            subtitle: Text(
              '${plugin.local
                  ? '本地 · 未审核'
                  : plugin.channel == 'production'
                  ? '官方市场 · 已审核'
                  : '测试市场'} · ${manifest.version}${plugin.enabled ? '' : '\n${plugin.reason}'}',
            ),
            trailing: PopupMenuButton<String>(
              onSelected: (action) => perform(context, () async {
                switch (action) {
                  case 'enable':
                    await PluginsScreen._consent(
                      context,
                      ref,
                      extensions.host.prepareEnable(plugin.key),
                    );
                  case 'disable':
                    await extensions.disable(plugin.key);
                  case 'remove':
                    if (await confirm(
                      context,
                      title: '移除插件？',
                      body: '移除制品和授权，不影响其他插件或阅读数据。',
                      accept: '移除',
                      destructive: true,
                    )) {
                      await extensions.remove(plugin.key);
                    }
                }
              }),
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: plugin.enabled ? 'disable' : 'enable',
                  child: Text(plugin.enabled ? '停用并撤销授权' : '重新授权启用'),
                ),
                const PopupMenuItem(value: 'remove', child: Text('移除')),
              ],
            ),
          ),
          OverflowBar(
            children: [
              if (fallback != null)
                TextButton.icon(
                  onPressed: () => PluginsScreen._install(
                    context,
                    ref,
                    fallback,
                    rollback: true,
                  ),
                  icon: const Icon(Icons.restore),
                  label: Text('回退至 ${fallback.manifest.version}'),
                ),
              if (manifest.kind == 'theme')
                TextButton.icon(
                  onPressed: plugin.enabled
                      ? () => perform(
                          context,
                          () => extensions.selectTheme(
                            extensions.activeTheme == plugin.key
                                ? null
                                : plugin.key,
                          ),
                        )
                      : null,
                  icon: Icon(
                    extensions.activeTheme == plugin.key
                        ? Icons.check_circle
                        : Icons.palette_outlined,
                  ),
                  label: Text(
                    extensions.activeTheme == plugin.key
                        ? '正在使用 · 点击还原'
                        : '应用主题',
                  ),
                ),
              if (manifest.kind == 'share')
                TextButton.icon(
                  onPressed: plugin.enabled
                      ? () => perform(
                          context,
                          () => extensions.selectShare(
                            extensions.activeShare == plugin.key
                                ? null
                                : plugin.key,
                          ),
                        )
                      : null,
                  icon: const Icon(Icons.share_outlined),
                  label: Text(
                    extensions.activeShare == plugin.key ? '默认分享插件' : '设为分享插件',
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
