import '../core/edition.dart';
import '../core/reader.dart';
import '../core/values.dart';

const dealModes = <String, String>{
  'all': '全部',
  'ai': 'AI 资源',
  'recurring': '长期资源',
  'limited': '限时福利',
  'changes': '变化监控',
  'mine': '我的福利',
};

const dealCriteria = <String, String>{
  'api': '可用 API',
  'web': '网页免费',
  'free': '免费',
  'card': '无需绑卡',
  'safe': '不自动续费',
  'live': '已核实',
  'claimed': '已领取',
  'theme': '主题实测可用',
};

class NewsFeed {
  const NewsFeed(this.stories, this.lead, this.ranking);
  final List<Story> stories;
  final Story? lead;
  final Map<String, int> ranking;
  List<Story> get ordered => [?lead, ...stories];

  factory NewsFeed.select(ReaderModel reader, String tab) {
    final issue = reader.issue;
    if (issue == null) return const NewsFeed([], null, {});
    if (tab == 'hot') return trending(issue, reader.visible, reader.now());
    if (tab != 'picks') {
      return NewsFeed(
        issue.stories
            .where(
              (story) =>
                  story.channel == tab &&
                  !reader.gone(story.key) &&
                  (story.kind != 'notice' || story.card.active(reader.now())),
            )
            .toList(),
        null,
        {},
      );
    }
    final stories = reader.visible;
    final lead = issue.lead(reader.now(), stories);
    return NewsFeed(
      stories.where((story) => story.key != lead?.key).toList(),
      lead,
      {},
    );
  }

  static NewsFeed trending(Edition issue, List<Story> visible, DateTime now) {
    const empty = NewsFeed([], null, {});
    final generated = issue.manifest.generated;
    const window = Duration(hours: 24);
    if (now.isBefore(generated) || now.difference(generated) >= window) {
      return empty;
    }
    final events = {
      for (final story in visible.where((item) => item.isEvent))
        story.id: story,
    };
    final counts = <String, int>{};
    final timestamps = <String, DateTime>{};
    try {
      for (final entry in issue.home.objects('hot')) {
        final id = entry.require('item_id');
        final date = entry.requiredTime('latest_at');
        if (!events.containsKey(id)) continue;
        if (entry.positive('count') < 2 ||
            counts.containsKey(id) ||
            date.isAfter(generated) ||
            generated.difference(date) >= window) {
          return empty;
        }
        counts[id] = entry.integer('count');
        timestamps[id] = date;
      }
    } on FormatException {
      return empty;
    }
    if (counts.length < 3) return empty;
    final keys = counts.keys.toList()
      ..sort((left, right) {
        final count = counts[right]!.compareTo(counts[left]!);
        if (count != 0) return count;
        final recent = timestamps[right]!.compareTo(timestamps[left]!);
        return recent != 0 ? recent : left.compareTo(right);
      });
    return NewsFeed([for (final id in keys) events[id]!], null, counts);
  }
}

class RadarFilter {
  const RadarFilter({
    this.mode = 'all',
    this.selected = const {},
    this.query = '',
    this.sort = 'change',
    this.region = '',
    this.platform = '',
    this.cycle = '',
  });
  final String mode;
  final Set<String> selected;
  final String query;
  final String sort;
  final String region;
  final String platform;
  final String cycle;

  RadarFilter copy({
    String? mode,
    Set<String>? selected,
    String? query,
    String? sort,
    String? region,
    String? platform,
    String? cycle,
  }) => RadarFilter(
    mode: mode ?? this.mode,
    selected: selected ?? this.selected,
    query: query ?? this.query,
    sort: sort ?? this.sort,
    region: region ?? this.region,
    platform: platform ?? this.platform,
    cycle: cycle ?? this.cycle,
  );

  int get count =>
      selected.length +
      [cycle, region, platform].where((value) => value.isNotEmpty).length;

  List<Story> apply(ReaderModel model) {
    final time = model.now();
    final results = (model.issue?.stories ?? const <Story>[]).where((story) {
      if (!story.isDeal || model.gone(story.key)) return false;
      final deal = story.deal;
      final active = deal.status(time) == '已核实';
      if (mode == 'mine' &&
          !model.has('following', story.key) &&
          !model.has('claims', story.key)) {
        return false;
      }
      if (mode == 'limited' && deal.ends == null) return false;
      if (mode == 'recurring' && deal.ends != null) return false;
      if (mode == 'ai' && deal.category != 'ai') return false;
      if (mode == 'changes' &&
          deal.data.objects('history').length < 2 &&
          deal.data.str('status') == 'verified') {
        return false;
      }
      if (![
        story.title,
        story.summary,
        story.publisher,
        deal.conditions,
        deal.quota,
        deal.data.str('region'),
        deal.data.str('platform'),
      ].join(' ').toLowerCase().contains(query.trim().toLowerCase())) {
        return false;
      }
      if ((region.isNotEmpty && region != deal.data.str('region')) ||
          (platform.isNotEmpty && platform != deal.data.str('platform')) ||
          (cycle.isNotEmpty && cycle != deal.cycle)) {
        return false;
      }
      return selected.every(
        (rule) => switch (rule) {
          'api' => deal.isApi && active,
          'web' =>
            !deal.isApi &&
                deal.data.strings('capabilities').contains('web') &&
                deal.data.integer('price_minor', -1) == 0 &&
                active,
          'free' => deal.data.integer('price_minor', -1) == 0,
          'card' => deal.data['payment_required'] == false,
          'safe' => deal.data['auto_renew'] == false,
          'live' => active,
          'claimed' => model.has('claims', story.key),
          'theme' =>
            active &&
                deal.isApi &&
                deal.data
                    .objects('compatibility')
                    .any(
                      (entry) =>
                          entry.str('task') == 'theme_generation' &&
                          entry.str('status') == 'verified' &&
                          entry.requiredTime('verified_at').isBefore(time) &&
                          (entry.time('valid_until')?.isAfter(time) ?? false),
                    ),
          _ => false,
        },
      );
    }).toList();
    int compare(DateTime? left, DateTime? right) {
      if (left == null) return right == null ? 0 : 1;
      if (right == null) return -1;
      return left.compareTo(right);
    }

    results.sort((left, right) {
      final order = switch (sort) {
        'end' => compare(left.deal.ends, right.deal.ends),
        'verified' => compare(right.deal.verified, left.deal.verified),
        _ => compare(right.updated, left.updated),
      };
      return order != 0 ? order : left.id.compareTo(right.id);
    });
    return results;
  }
}
