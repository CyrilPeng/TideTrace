import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../core/analytics.dart';
import '../core/edition.dart';
import '../core/reader.dart';
import '../core/values.dart';
import '../design/design.dart';
import '../design/tide_art.dart';
import '../design/widgets.dart';
import '../extensions/extension_controller.dart';
import 'tiles.dart';

class ReaderScreen extends ConsumerWidget {
  const ReaderScreen({
    super.key,
    required this.story,
    this.inline = false,
    this.offline = false,
    this.close,
  });
  final Story story;
  final bool inline;
  final bool offline;
  final VoidCallback? close;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(readerProvider);
    if (model.gone(story.key)) {
      return Screen(
        title: '内容已撤回',
        child: Blank(
          '这篇内容已由来源撤回',
          model.record('gone/${story.space}', story.id)?.str('reason') ??
              '旧正文和分享入口已停用。',
          icon: Icons.unpublished_outlined,
          action: inline
              ? FilledButton(onPressed: close, child: const Text('返回列表'))
              : null,
        ),
      );
    }
    final current = model.published(story) ?? story;
    return _ReadingSession(
      key: ValueKey((current.key, current.revision, offline)),
      story: current,
      inline: inline,
      offline: offline,
      close: close,
    );
  }
}

class _ReadingSession extends ConsumerStatefulWidget {
  const _ReadingSession({
    super.key,
    required this.story,
    required this.inline,
    required this.offline,
    required this.close,
  });
  final Story story;
  final bool inline;
  final bool offline;
  final VoidCallback? close;

  @override
  ConsumerState<_ReadingSession> createState() => _ReadingSessionState();
}

class _ReadingSessionState extends ConsumerState<_ReadingSession> {
  late Future<ReadingContent> _loading;
  late final ScrollController _scroll;
  Timer? _savePosition;
  bool _viewed = false;
  int _previousRevision = 0;

  @override
  void initState() {
    super.initState();
    final model = ref.read(readerProvider);
    _previousRevision =
        model.record('seen', widget.story.key)?.integer('revision') ?? 0;
    _scroll = ScrollController(
      initialScrollOffset:
          model.record('progress', widget.story.key)?.decimal('offset') ?? 0,
    )..addListener(_positionChanged);
    _loading = _load();
  }

  @override
  void didUpdateWidget(_ReadingSession oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!sameReadingCard(oldWidget.story, widget.story)) {
      _loading = _load();
    }
  }

  Future<ReadingContent> _load() async {
    final model = ref.read(readerProvider);
    if (widget.offline) {
      final offline = await model.offlineReading(widget.story.key);
      if (offline == null) {
        throw const UserProblem('离线副本已移除或来源已停止授权');
      }
      return offline;
    }
    final story = await model.detail(widget.story);
    return (story: story, current: story);
  }

  void _positionChanged() {
    _savePosition?.cancel();
    _savePosition = Timer(const Duration(milliseconds: 500), () {
      if (!mounted || !_scroll.hasClients || !_viewed) return;
      ref.read(readerProvider).put('progress', widget.story.key, {
        'offset': _scroll.offset,
        'revision': widget.story.revision,
        'at': stamp(DateTime.now()),
      });
    });
  }

  @override
  void dispose() {
    _savePosition?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _share(Story story) async {
    if (story.isPrivate &&
        !await confirm(
          context,
          title: '分享私人订阅链接？',
          body: '请检查链接中是否包含个人令牌、阅读状态或其他敏感参数。潮迹只分享公开地址，不上传正文。',
          accept: '继续分享',
        )) {
      return;
    }
    if (!mounted) return;
    await perform(context, () async {
      if (story.isDeal) {
        await ref.read(readerProvider).verifyDeal(story);
        if (!mounted) return;
      }
      final extensions = ref.read(extensionProvider);
      final plugin = extensions.activeShare;
      final text = plugin == null
          ? '${story.title}\n${story.url}'
          : extensions.share(plugin, story);
      await SharePlus.instance.share(
        ShareParams(text: text, subject: story.title),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ReadingContent>(
      future: _loading,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Screen(
            title: '正在读取',
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return Screen(
            title: '暂时无法阅读',
            child: Blank(
              '内容尚未准备好',
              publicError(snapshot.error ?? const UserProblem('读取失败')),
              icon: Icons.cloud_off_outlined,
              action: FilledButton.icon(
                onPressed: () => setState(() => _loading = _load()),
                icon: const Icon(Icons.refresh),
                label: const Text('重试'),
              ),
            ),
          );
        }
        final (:story, :current) = snapshot.data!;
        final oldCopy = story.revision != current.revision;
        if (!_viewed && !oldCopy) {
          _viewed = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) ref.read(readerProvider).viewed(story);
          });
        }
        return _ArticleView(
          story: story,
          current: current,
          scroll: _scroll,
          inline: widget.inline,
          close: widget.close,
          previousRevision: _previousRevision,
          share: () => _share(story),
        );
      },
    );
  }
}

Future<void> _openDealLink(
  BuildContext context,
  ReaderModel model,
  Story story,
  Uri target, {
  String? explanation,
  bool claim = false,
}) async {
  if (model.isSample(story) || target.host.endsWith('.example')) {
    await openWebsite(context, target.toString(), demo: true);
    return;
  }
  if (!await confirm(
        context,
        title: '打开外部网站？',
        body: [?explanation, '将访问 ${target.origin}，请留意原站条款。'].join('\n\n'),
        accept: '继续访问',
      ) ||
      !context.mounted) {
    return;
  }
  await perform(context, () async {
    await model.verifyDeal(story);
    if (!context.mounted) return;
    await openWebsite(
      context,
      target.toString(),
      ask: false,
      demo: model.isSample(story),
      stillValid: () =>
          !model.gone(story.key) &&
          (!claim || story.deal.destination(model.now()) == target),
    );
  });
}

VoidCallback? _referenceAction(
  BuildContext context,
  ReaderModel model,
  Story story,
  String url, {
  String? explanation,
  bool oldCopy = false,
}) {
  if (!story.isDeal) {
    return () => openWebsite(
      context,
      url,
      demo: model.isSample(story),
      explanation: explanation,
    );
  }
  final claim = webUri(story.deal.data.str('claim_url'));
  final target = webUri(url);
  if (oldCopy || claim == null || target == null) return null;
  Uri canonical(Uri uri) => uri.path.isEmpty
      ? uri.replace(path: '/').removeFragment()
      : uri.removeFragment();
  if (canonical(claim) == canonical(target)) return null;
  return () =>
      _openDealLink(context, model, story, target, explanation: explanation);
}

class _ArticleView extends ConsumerWidget {
  const _ArticleView({
    required this.story,
    required this.current,
    required this.scroll,
    required this.inline,
    required this.close,
    required this.previousRevision,
    required this.share,
  });
  final Story story;
  final Story current;
  final ScrollController scroll;
  final bool inline;
  final VoidCallback? close;
  final int previousRevision;
  final Future<void> Function() share;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(readerProvider);
    final design = context.design;
    final settings = model.settings;
    final size = settings.decimal('fontSize', 17).clamp(14.0, 26.0);
    final height = settings.decimal('lineHeight', 1.85).clamp(1.4, 2.3);
    final isDeal = story.isDeal;
    final oldCopy = current.revision != story.revision;
    VoidCallback? referenceAction(String url) =>
        _referenceAction(context, model, story, url, oldCopy: oldCopy);
    final openOriginal = _referenceAction(
      context,
      model,
      story,
      story.url,
      oldCopy: oldCopy,
      explanation: story.isPrivate
          ? '私人订阅链接可能含有个人参数，请先核对。'
          : '由 ${story.publisher} 提供的原文入口。',
    );
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !inline,
        leading: inline
            ? IconButton(
                onPressed: close,
                icon: const Icon(Icons.close),
                tooltip: '关闭阅读',
              )
            : null,
        title: Text(
          isDeal
              ? '福利详情'
              : story.isEvent
              ? '事件阅读'
              : '阅读',
        ),
        actions: [
          IconButton(
            onPressed: () =>
                perform(context, () => model.toggle('saved', story)),
            icon: Icon(
              model.has('saved', story.key)
                  ? Icons.bookmark
                  : Icons.bookmark_border,
            ),
            tooltip: model.has('saved', story.key) ? '取消收藏' : '收藏',
          ),
          if (openOriginal != null)
            IconButton(
              onPressed: share,
              icon: const Icon(Icons.share_outlined),
              tooltip: '分享',
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: SelectionArea(
          child: ListView(
            controller: scroll,
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 48),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (oldCopy) ...[
                        HintBox(
                          '这是第 ${story.revision} 次修订的离线旧版，当前发布的是第 ${current.revision} 次修订。',
                          warning: true,
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (!design.minimal &&
                          !design.data &&
                          !story.isPrivate) ...[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(design.radius),
                          child: SizedBox(
                            height: design.magazine ? 240 : 176,
                            width: double.infinity,
                            child: TideArt(theme: story.channel),
                          ),
                        ),
                        const SizedBox(height: 24),
                      ],
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          Label(kindName(story), icon: kindIcon(story)),
                          if (story.card.flag('ai_assisted'))
                            const Label(
                              'AI 辅助整理',
                              icon: Icons.smart_toy_outlined,
                            ),
                          if (model.isSample(story))
                            const Label('虚构样刊', icon: Icons.science_outlined),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        story.title,
                        style: design.headline(design.magazine ? 36 : 30),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        story.summary,
                        style: context.type.titleMedium?.copyWith(
                          height: 1.7,
                          color: context.colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          Text(
                            story.publisher,
                            style: context.type.labelLarge?.copyWith(
                              color: context.colors.primary,
                            ),
                          ),
                          if (story.author.isNotEmpty)
                            Text('· ${story.author}'),
                          Text(
                            '· ${localTime(story.published, year: true)}',
                            style: context.type.bodySmall,
                          ),
                        ],
                      ),
                      if (story.card.str('disclosure').isNotEmpty) ...[
                        const SizedBox(height: 16),
                        HintBox(
                          story.card.str('disclosure'),
                          title: '合作与利益披露',
                          icon: Icons.handshake_outlined,
                        ),
                      ],
                      const SizedBox(height: 20),
                      const Divider(),
                      if (isDeal && current.isDeal)
                        DealPanel(story: current, oldCopy: oldCopy),
                      if (story.isEvent)
                        EventTimeline(
                          story: story,
                          previousRevision: previousRevision,
                        ),
                      if (story.hasDetail && story.blocks.isNotEmpty)
                        ArticleBlocks(
                          story: story,
                          dealLink: referenceAction,
                          fontSize: size,
                          lineHeight: height,
                        )
                      else if (!isDeal)
                        const Blank(
                          '原文在其他网站',
                          '该来源只授权展示摘要。请前往原站阅读全文，潮迹不会绕过登录或付费限制。',
                          icon: Icons.open_in_new,
                        ),
                      if (story.references.isNotEmpty) ...[
                        const Section('报道与证据', caption: '事实可以追溯到原始出处，转载不重复计数。'),
                        Surface(
                          child: Column(
                            children: [
                              for (final (index, reference)
                                  in story.references.indexed) ...[
                                if (index > 0)
                                  const Divider(indent: 16, endIndent: 16),
                                _referenceTile(
                                  reference,
                                  referenceAction(reference.str('url')),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 28),
                      Surface(
                        border: true,
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('来源与阅读边界', style: context.type.titleSmall),
                            const SizedBox(height: 8),
                            Text(
                              story.isPrivate
                                  ? '此内容来自你添加的私人订阅。来源决定正文与链接，官方不会接收或干预这份清单。'
                                  : '出版：${story.publisher}\n更新：${localTime(story.updated, year: true)}\n本文与收藏、稍后读、主动离线分别保存。',
                              style: context.type.bodySmall?.copyWith(
                                height: 1.7,
                              ),
                            ),
                            if (openOriginal != null) ...[
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                onPressed: openOriginal,
                                icon: const Icon(Icons.open_in_new),
                                label: Text(
                                  model.isSample(story) ? '查看示例出处' : '在浏览器打开原文',
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (story.canSaveOffline) ...[
                        const SizedBox(height: 12),
                        ActionRow(
                          Icons.download_for_offline_outlined,
                          model.has('offline', story.key)
                              ? '已保存到离线阅读'
                              : '主动保存，离线可读',
                          () => perform(
                            context,
                            () => model.toggle('offline', story),
                          ),
                          subtitle: '只保存来源允许离线使用的内容，与收藏和稍后读互不影响。',
                          trailing: Icon(
                            model.has('offline', story.key)
                                ? Icons.check_circle
                                : Icons.download_outlined,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _referenceTile(Json reference, VoidCallback? open) => ListTile(
  leading: const Icon(Icons.source_outlined),
  title: Text(
    reference.str('title').isEmpty
        ? reference.str('publisher')
        : reference.str('title'),
  ),
  subtitle: Text(
    '${reference.str('publisher')} · ${localTime(reference.time('published_at'))}',
  ),
  trailing: open == null ? null : const Icon(Icons.open_in_new, size: 18),
  onTap: open,
);

class ArticleBlocks extends StatelessWidget {
  const ArticleBlocks({
    super.key,
    required this.story,
    this.dealLink,
    required this.fontSize,
    required this.lineHeight,
  });
  final Story story;
  final VoidCallback? Function(String url)? dealLink;
  final double fontSize;
  final double lineHeight;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final block in story.blocks)
          Padding(
            padding: const EdgeInsets.only(top: 20),
            child: _block(context, block),
          ),
      ],
    );
  }

  Widget _block(BuildContext context, Json block) {
    final type = block.str('type', 'paragraph');
    final text = block.str('text');
    final body = context.type.bodyLarge!.copyWith(
      fontSize: fontSize,
      height: lineHeight,
      color: context.design.ink,
    );
    switch (type) {
      case 'heading':
        return Text(text, style: context.design.headline(fontSize + 6));
      case 'quote':
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(width: 3, color: context.colors.primary),
            ),
          ),
          child: Text(text, style: body.copyWith(fontStyle: FontStyle.italic)),
        );
      case 'code':
        return Surface(
          fill: context.colors.surfaceContainerHighest,
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Text(
                text,
                style: body.copyWith(fontFamily: 'monospace', height: 1.55),
              ),
            ),
          ),
        );
      case 'list':
        final entries = block['items'] is List
            ? block['items'] as List
            : const [];
        return Column(
          children: [
            for (final entry in entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('•  ', style: body),
                    Expanded(child: Text(entry.toString(), style: body)),
                  ],
                ),
              ),
          ],
        );
      case 'link':
      case 'image':
        final url = block.str('url');
        final open = story.isDeal
            ? dealLink?.call(url)
            : () => openWebsite(context, url);
        if (type == 'link') {
          final label = text.isEmpty ? url : text;
          return open == null
              ? Text(label, style: body)
              : ActionRow(Icons.link, label, open);
        }
        if (open == null) {
          return Text(text.isEmpty ? '来源图片' : text, style: body);
        }
        return Surface(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              const Icon(Icons.image_outlined, size: 38),
              const SizedBox(height: 8),
              Text(text.isEmpty ? '来源图片' : text, textAlign: TextAlign.center),
              if (webUri(url, allowHttp: true) != null)
                TextButton(onPressed: open, child: const Text('按隐私设置打开图片')),
            ],
          ),
        );
      case 'divider':
        return const Divider();
      default:
        return Text(text, style: body);
    }
  }
}

class EventTimeline extends StatelessWidget {
  const EventTimeline({
    super.key,
    required this.story,
    required this.previousRevision,
  });
  final Story story;
  final int previousRevision;

  @override
  Widget build(BuildContext context) {
    if (story.correction.isNotEmpty) {
      return Column(
        children: [
          HintBox(
            story.correction,
            title: '本次更正',
            icon: Icons.fact_check_outlined,
            warning: true,
          ),
          _timeline(context),
        ],
      );
    }
    return _timeline(context);
  }

  Widget _timeline(BuildContext context) {
    final nodes = story.timeline;
    if (nodes.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Section(
          previousRevision > 0 ? '自上次阅读后的变化' : '前情与进展',
          caption: '按时间倒序排列；报道时间不等于因果。',
        ),
        for (final node in nodes) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                children: [
                  Icon(
                    node.integer('revision') > previousRevision
                        ? Icons.fiber_new
                        : Icons.circle,
                    size: node.integer('revision') > previousRevision ? 28 : 12,
                    color: context.colors.primary,
                  ),
                  Container(
                    width: 1,
                    height: 92,
                    color: context.colors.outlineVariant,
                  ),
                ],
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        localTime(node.requiredTime('at'), year: true),
                        style: context.type.labelMedium?.copyWith(
                          color: context.colors.primary,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        node.str('title'),
                        style: context.type.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        node.str('text'),
                        style: context.type.bodyMedium?.copyWith(height: 1.65),
                      ),
                      if (node.objects('references').isNotEmpty)
                        Text(
                          '${node.objects('references').length} 份可核实出处',
                          style: context.type.bodySmall,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class DealPanel extends ConsumerWidget {
  const DealPanel({super.key, required this.story, this.oldCopy = false});
  final Story story;
  final bool oldCopy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(readerProvider);
    if (model.gone(story.key)) return const SizedBox.shrink();
    final deal = story.deal;
    final now = model.now();
    final status = deal.status(now);
    final destination = oldCopy ? null : deal.destination(now);
    final claimed = model.has('claims', story.key);
    final following = model.has('following', story.key);
    final reminder = model.has('reminders', story.key);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Surface(
          fill: status == '已核实'
              ? context.colors.primaryContainer
              : context.colors.surfaceContainerHighest,
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      deal.quota.isEmpty ? deal.price : deal.quota,
                      style: context.design.headline(27),
                    ),
                  ),
                  Label(
                    status,
                    icon: status == '已核实'
                        ? Icons.verified_outlined
                        : Icons.schedule,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _fact(context, '实际价格', deal.price),
              _fact(context, '刷新 / 领取周期', deal.cycle),
              _fact(context, '支付条件', '${deal.payment} · ${deal.renewal}'),
              _fact(
                context,
                '地区与平台',
                '${deal.data.str('region')} · ${deal.data.str('platform')}',
              ),
              _fact(context, '适用条件', deal.conditions),
              _fact(context, '最近核实', localTime(deal.verified, year: true)),
              _fact(context, '核实有效期', localTime(deal.valid, year: true)),
              if (deal.ends != null)
                _fact(
                  context,
                  '领取截止',
                  '${localTime(deal.ends, year: true)} · ${zoneLabel(deal.ends!)}',
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: destination == null
              ? null
              : () async {
                  await AnalyticsService(
                    model.store,
                    model.transport,
                    endpoint: model.config.feedback,
                  ).record('deal_click');
                  if (!context.mounted) return;
                  await _openDealLink(
                    context,
                    model,
                    story,
                    destination,
                    claim: true,
                    explanation:
                        '由 ${story.publisher} 提供。${deal.payment}，${deal.renewal}。潮迹不代领、不代付，也不保证第三方资格。',
                  );
                },
          icon: const Icon(Icons.open_in_new),
          label: Text(
            oldCopy && status == '已核实'
                ? '请打开当前版本核实领取条件'
                : model.isSample(story)
                ? '查看示例领取入口'
                : status == '已核实'
                ? '核对条件并前往'
                : '当前不可领取',
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilterChip(
              selected: following,
              onSelected: (_) =>
                  perform(context, () => model.toggle('following', story)),
              avatar: Icon(
                following ? Icons.star : Icons.star_border,
                size: 18,
              ),
              label: Text(following ? '已关注变化' : '关注此资源'),
            ),
            FilterChip(
              selected: claimed,
              onSelected: (_) =>
                  perform(context, () => model.toggle('claims', story)),
              avatar: Icon(
                claimed ? Icons.check_circle : Icons.check_circle_outline,
                size: 18,
              ),
              label: Text(claimed ? '已标记领取' : '标记为已领取'),
            ),
            FilterChip(
              selected: reminder,
              onSelected: following
                  ? (_) => perform(
                      context,
                      () => model.setReminder(story, !reminder),
                    )
                  : null,
              avatar: const Icon(Icons.notifications_none, size: 18),
              label: const Text('变化提醒'),
            ),
          ],
        ),
        if (reminder) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => _editQuietHours(context, model),
              icon: const Icon(Icons.do_not_disturb_on_outlined),
              label: Text('静默时段 ${_quietLabel(model)}'),
            ),
          ),
          Text(
            '同一修订只提醒一次；取消关注会同时取消提醒。后台频率由系统决定，打开 App 或回到前台时会补查，截止定时依赖平台能力。',
            style: context.type.bodySmall,
          ),
        ],
        if (claimed)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('“已领取”只是你的个人记录，不代表潮迹验证了账户或发放结果。'),
          ),
        if (deal.data.objects('history').isNotEmpty) ...[
          const Section('条件变化', caption: '保留历史，不用旧额度承诺当前权益。'),
          Surface(
            child: Column(
              children: [
                for (final entry in deal.data.objects('history').reversed)
                  ListTile(
                    leading: const Icon(Icons.history),
                    title: Text(entry.str('text')),
                    subtitle: Text(localTime(entry.time('at'), year: true)),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        TextButton.icon(
          onPressed: model.isSample(story)
              ? () => flash(context, '样刊反馈不会发送。正式服务接入后可提交真实线索。')
              : story.space != officialSpace
              ? () => flash(context, '自建与第三方内容不会发送到官方反馈服务。')
              : () => _feedback(context, model),
          icon: const Icon(Icons.flag_outlined),
          label: const Text('报告条件变化或失效'),
        ),
        const Divider(height: 32),
      ],
    );
  }

  Widget _fact(BuildContext context, String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 112, child: Text(label, style: context.type.bodySmall)),
        Expanded(
          child: Text(
            value,
            style: context.type.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              height: 1.5,
            ),
          ),
        ),
      ],
    ),
  );

  String _quietLabel(ReaderModel model) {
    String format(int value) =>
        '${(value ~/ 60).toString().padLeft(2, '0')}:${(value % 60).toString().padLeft(2, '0')}';
    final quiet = model.quietHours;
    return quiet.start == quiet.end
        ? '已关闭'
        : '${format(quiet.start)}–${format(quiet.end)}';
  }

  Future<void> _editQuietHours(BuildContext context, ReaderModel model) async {
    final quiet = model.quietHours;
    final start = await showTimePicker(
      context: context,
      helpText: '静默开始；起止相同则关闭静默',
      initialTime: TimeOfDay(hour: quiet.start ~/ 60, minute: quiet.start % 60),
    );
    if (start == null || !context.mounted) return;
    final end = await showTimePicker(
      context: context,
      helpText: '静默结束',
      initialTime: TimeOfDay(hour: quiet.end ~/ 60, minute: quiet.end % 60),
    );
    if (end == null || !context.mounted) return;
    await perform(
      context,
      () => model.configure({
        'quietStart': start.hour * 60 + start.minute,
        'quietEnd': end.hour * 60 + end.minute,
      }),
      success: '静默时段已更新',
    );
  }

  Future<void> _feedback(BuildContext context, ReaderModel model) async {
    if (story.space != officialSpace || model.isSample(story)) return;
    final result = await showDialog<({String type, String text})>(
      context: context,
      builder: (context) => const _FeedbackDialog(),
    );
    if (result == null || !context.mounted) return;
    await perform(context, () async {
      final endpoint = model.config.feedback;
      if (endpoint == null) throw const UserProblem('尚未配置反馈接收服务');
      await model.transport.fetch(
        endpoint.resolve('/feedback'),
        method: 'POST',
        headers: const {'content-type': 'application/json'},
        body: {'item_id': story.id, 'type': result.type, 'text': result.text},
      );
    }, success: '线索已提交，编辑核实后才会更新公开条件');
  }
}

class _FeedbackDialog extends StatefulWidget {
  const _FeedbackDialog();

  @override
  State<_FeedbackDialog> createState() => _FeedbackDialogState();
}

class _FeedbackDialogState extends State<_FeedbackDialog> {
  final _controller = TextEditingController();
  final _type = ValueNotifier('change');

  @override
  void dispose() {
    _controller.dispose();
    _type.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('提交资源线索'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ValueListenableBuilder(
          valueListenable: _type,
          builder: (context, value, _) => DropdownButtonFormField<String>(
            initialValue: value,
            items: const [
              DropdownMenuItem(value: 'change', child: Text('条件发生变化')),
              DropdownMenuItem(value: 'invalid', child: Text('已经失效')),
              DropdownMenuItem(value: 'claim', child: Text('领取结果反馈')),
            ],
            onChanged: (next) => _type.value = next ?? 'change',
            decoration: const InputDecoration(labelText: '反馈类型'),
          ),
        ),
        TextField(
          controller: _controller,
          maxLines: 4,
          maxLength: 1000,
          decoration: const InputDecoration(
            labelText: '公开依据与说明',
            hintText: '请勿填写账号、密钥或订单信息',
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (
          type: _type.value,
          text: _controller.text.trim(),
        )),
        child: const Text('提交'),
      ),
    ],
  );
}
