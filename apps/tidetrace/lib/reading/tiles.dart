import 'package:flutter/material.dart';

import '../core/edition.dart';
import '../core/reader.dart';
import '../core/values.dart';
import '../design/design.dart';
import '../design/tide_art.dart';
import '../design/widgets.dart';

String kindName(Story story) => switch (story.kind) {
  'event' => '事件',
  'brief' => '简讯',
  'opinion' => '观点',
  'original' => '原创',
  'deal' => '福利',
  'notice' => '公告',
  _ => '订阅',
};

IconData kindIcon(Story story) => switch (story.kind) {
  'event' => Icons.timeline_rounded,
  'brief' => Icons.bolt_outlined,
  'opinion' => Icons.format_quote_rounded,
  'original' => Icons.draw_outlined,
  'deal' => Icons.radar_rounded,
  'notice' => Icons.campaign_outlined,
  _ => Icons.rss_feed_rounded,
};

String readingDate(DateTime? value, DateTime today) {
  if (value == null) return '时间未知';
  final local = value.toLocal();
  final date = today.toLocal();
  final time =
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  if (DateUtils.isSameDay(local, date)) return time;
  if (DateUtils.isSameDay(
    local,
    DateTime(date.year, date.month, date.day - 1),
  )) {
    return '昨天 $time';
  }
  return localTime(value, clock: false, year: local.year != date.year);
}

class FeatureStory extends StatelessWidget {
  const FeatureStory({
    super.key,
    required this.story,
    required this.open,
    this.selected = false,
    this.label = '编辑精选',
  });
  final Story story;
  final VoidCallback open;
  final bool selected;
  final String label;
  @override
  Widget build(BuildContext context) {
    final design = context.design;
    final art = !design.minimal && !design.data;
    final foreground = art ? Colors.white : context.colors.onSurface;
    final meta = art
        ? const Color(0xffeffff9)
        : context.colors.onSurfaceVariant;
    final progress = story.isEvent && story.timeline.isNotEmpty
        ? '${story.timeline.length} 个进展'
        : kindName(story);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(design.radius),
      side: selected || !art
          ? BorderSide(color: context.colors.primary, width: selected ? 2 : 1)
          : BorderSide.none,
    );
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        shape: shape,
        clipBehavior: Clip.antiAlias,
        color: context.colors.surface,
        child: Stack(
          children: [
            if (art) Positioned.fill(child: TideArt(theme: story.channel)),
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: open,
                child: LayoutBuilder(
                  builder: (context, box) {
                    final wide = box.maxWidth >= 490;
                    final large =
                        MediaQuery.textScalerOf(context).scale(16) > 22;
                    final inset = wide ? 28.0 : 18.0;
                    return Container(
                      width: double.infinity,
                      padding: EdgeInsets.all(art ? inset : 14),
                      decoration: art
                          ? const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Color(0x00000000), Color(0x50000000)],
                              ),
                            )
                          : null,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Label(
                            label,
                            icon: story.isEvent
                                ? Icons.timeline
                                : Icons.auto_awesome_rounded,
                            foreground: art ? Colors.white : null,
                            background: art ? const Color(0x30ffffff) : null,
                          ),
                          SizedBox(
                            height: design.compact
                                ? 12
                                : !art
                                ? 16
                                : design.magazine
                                ? 74
                                : wide
                                ? 54
                                : 38,
                          ),
                          Padding(
                            padding: EdgeInsets.only(
                              right: art && !large ? box.maxWidth * .09 : 0,
                            ),
                            child: Text(
                              story.title,
                              style: design
                                  .headline(
                                    design.data
                                        ? 20
                                        : design.magazine
                                        ? 28
                                        : wide
                                        ? 27
                                        : 22,
                                  )
                                  .copyWith(color: foreground),
                            ),
                          ),
                          if (!design.compact && story.summary.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text(
                              story.summary,
                              style: TextStyle(
                                color: meta,
                                height: 1.65,
                                fontSize: 14,
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${story.publisher}  ·  $progress',
                                  style: context.type.labelMedium?.copyWith(
                                    color: meta,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.arrow_forward_rounded,
                                size: 20,
                                color: foreground,
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class StoryRow extends StatelessWidget {
  const StoryRow({
    super.key,
    required this.model,
    required this.story,
    required this.open,
    this.selected = false,
    this.rank,
    this.caption,
    this.onHold,
    this.showArt = true,
  });
  final ReaderModel model;
  final Story story;
  final VoidCallback open;
  final VoidCallback? onHold;
  final bool selected;
  final int? rank;
  final String? caption;
  final bool showArt;
  @override
  Widget build(BuildContext context) {
    final style = context.design;
    final colors = context.colors;
    final compact = style.data || style.compact;
    final read = model.read(story);
    final followed = model.has('following', story.key);
    final saved = model.has('saved', story.key);
    final time = readingDate(story.published, model.now());
    final source = story.author.isEmpty ? story.publisher : story.author;
    final label = story.isPrivate ? story.publisher : kindName(story);
    final credit = story.isPrivate ? story.author : source;
    final information = [
      if (credit.isNotEmpty) credit,
      if (story.isEvent && story.timeline.isNotEmpty)
        '${story.timeline.length} 个进展',
      if (story.card.flag('ai_assisted')) 'AI 辅助',
      time,
    ].join('  ·  ');
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? colors.primaryContainer.withValues(alpha: .56)
            : Colors.transparent,
        child: InkWell(
          onTap: open,
          onLongPress: onHold,
          child: Padding(
            padding: EdgeInsets.symmetric(
              vertical: compact ? 11 : 16,
              horizontal: style.minimal ? 0 : 14,
            ),
            child: LayoutBuilder(
              builder: (context, box) {
                final illustration =
                    showArt &&
                    !style.apple &&
                    !style.minimal &&
                    !compact &&
                    !story.isPrivate &&
                    box.maxWidth > 264 &&
                    !story.isDeal &&
                    MediaQuery.textScalerOf(context).scale(16) <= 21 &&
                    const {'original', 'opinion', 'event'}.contains(story.kind);
                final artWidth = box.maxWidth > 480 ? 108.0 : 76.0;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (rank != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: Text(
                          rank.toString().padLeft(2, '0'),
                          style: style
                              .headline(19)
                              .copyWith(color: colors.primary),
                        ),
                      ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (!read && story.isPrivate)
                                Padding(
                                  padding: const EdgeInsets.only(right: 7),
                                  child: Icon(
                                    Icons.circle,
                                    size: 7,
                                    color: colors.primary,
                                    semanticLabel: '未读',
                                  ),
                                ),
                              Flexible(
                                child: Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.type.labelMedium?.copyWith(
                                    color: colors.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (followed)
                                Icon(
                                  Icons.star_rounded,
                                  size: 17,
                                  color: colors.primary,
                                  semanticLabel: '已关注',
                                ),
                              if (saved)
                                Icon(
                                  Icons.bookmark_rounded,
                                  size: 16,
                                  color: colors.primary,
                                  semanticLabel: '已收藏',
                                ),
                              if (story.card.str('disclosure').isNotEmpty)
                                Text(
                                  '  ·  合作披露',
                                  style: context.type.labelMedium,
                                ),
                              if (read)
                                Text(
                                  '  ·  已读',
                                  style: context.type.labelSmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            story.title,
                            style: style
                                .headline(
                                  compact
                                      ? 15
                                      : style.magazine
                                      ? 20
                                      : 17,
                                )
                                .copyWith(
                                  color: read
                                      ? colors.onSurfaceVariant
                                      : colors.onSurface,
                                  height: 1.48,
                                ),
                          ),
                          if (!compact &&
                              story.summary.isNotEmpty &&
                              story.title != story.summary) ...[
                            const SizedBox(height: 6),
                            Text(
                              story.summary,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: context.type.bodyMedium?.copyWith(
                                height: 1.5,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Text(
                            caption ?? information,
                            style: context.type.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          if (story.isDeal)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                '${story.deal.status(model.now())} · ${story.deal.price} · ${story.deal.payment} · ${story.deal.renewal}',
                                style: context.type.labelMedium,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (illustration)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, left: 14),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(
                            style.radius * .65,
                          ),
                          child: SizedBox(
                            width: artWidth,
                            height: artWidth * .93,
                            child: TideArt(theme: story.channel, compact: true),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class StoryGroup extends StatelessWidget {
  const StoryGroup({
    super.key,
    required this.items,
    required this.model,
    required this.open,
    this.selection,
    this.onHold,
    this.ranking = const {},
    this.showArt = true,
  });
  final List<Story> items;
  final ReaderModel model;
  final ValueChanged<Story> open;
  final ValueChanged<Story>? onHold;
  final String? selection;
  final Map<String, int> ranking;
  final bool showArt;
  @override
  Widget build(BuildContext context) => Surface(
    child: Column(
      children: [
        for (final (index, story) in items.indexed) ...[
          if (index > 0) const Divider(indent: 14, endIndent: 14),
          StoryRow(
            key: ValueKey(story.key),
            model: model,
            story: story,
            selected: selection == story.key,
            open: () => open(story),
            onHold: onHold == null ? null : () => onHold!(story),
            showArt: showArt,
            rank: ranking.isEmpty ? null : index + 1,
            caption: ranking.isEmpty
                ? null
                : '${ranking[story.id]} 家独立报道  ·  ${readingDate(story.updated, model.now())}',
          ),
        ],
      ],
    ),
  );
}
