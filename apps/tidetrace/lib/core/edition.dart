import 'dart:convert';

import 'values.dart';

const officialSpace = 'official';
const sampleSpace = 'sample';
const cardKinds = {'original', 'brief', 'opinion', 'event', 'deal', 'notice'};

class IssueManifest {
  const IssueManifest(
    this.origin,
    this.sequence,
    this.generated,
    this.home,
    this.withdrawals,
  );
  final Uri origin;
  final int sequence;
  final DateTime generated;
  final Uri home;
  final Uri withdrawals;

  factory IssueManifest.parse(Uri origin, Json map, {int previous = 0}) {
    if (map['major'] != 1 || map['major'] is! int) {
      throw const FormatException('暂不支持此版本的阅读协议');
    }
    final sequence = map.positive('sequence');
    if (sequence < previous) throw const FormatException('服务返回了更早一期，已保留当前内容');
    Uri index(String name) {
      final raw = map.require(name);
      final path = '/v1/releases/$sequence/$name.json';
      if (raw != path && raw != '${origin.origin}$path') {
        throw const FormatException('批次或索引地址不匹配');
      }
      return origin.resolve(path);
    }

    return IssueManifest(
      origin,
      sequence,
      map.requiredTime('generated_at'),
      index('home'),
      index('withdrawals'),
    );
  }

  Uri item(String id, int revision) =>
      origin.resolve('/v1/items/${identifier(id)}/$revision.json');

  List<Json> tombstones(Json data) {
    if (sequence != data.positive('sequence')) {
      throw const FormatException('撤回清单批次不一致');
    }
    final rows = data.objects('entries', required: true);
    for (final entry in rows) {
      identifier(entry.require('id'));
      entry.positive('revision');
      entry.require('reason');
    }
    return rows;
  }
}

class Story {
  const Story(this.space, this.card, [this.detail = const {}]);
  final String space;
  final Json card;
  final Json detail;
  String get id => card.str('id');
  String get key => '$space:$id';
  String get kind => card.str('kind');
  String get title => card.str('title');
  String get author => card.str('byline');
  String get summary => card.str('summary');
  String get publisher => card.str('publisher');
  String get url => card.str('url');
  String get channel => card.str('channel');
  int get revision => card.integer('revision', 1);
  DateTime? get published => card.time('published_at');
  DateTime? get updated => card.time('updated_at') ?? published;
  List<Json> get blocks => detail.objects('blocks');
  List<Json> get references => detail.objects('references');
  List<Json> get timeline => detail.objects('timeline')
    ..sort(
      (left, right) =>
          right.requiredTime('at').compareTo(left.requiredTime('at')),
    );
  String get correction => detail.str('correction');
  bool get isDemo => space == sampleSpace;
  bool get isOfficial => space == officialSpace || isDemo;
  bool get isPrivate =>
      space.startsWith('feed-') || space.startsWith('source-');
  bool get isEvent => kind == 'event';
  bool get isDeal => kind == 'deal';
  bool get hasDetail => detail.containsKey('blocks');
  bool get canSaveOffline =>
      hasDetail &&
      blocks.isNotEmpty &&
      card.flag(
        'allow_offline',
        kind == 'original' || kind == 'opinion' || isPrivate,
      );
  Deal get deal => Deal(card.record('deal'));
  Story withDetail(Json data) => Story(space, card, data);
  Story get metadata => Story(space, card);
  Json toJson() => {
    'space': space,
    'card': card,
    if (detail.isNotEmpty) 'detail': detail,
  };
  static Story restore(Json data) => Story(
    data.require('space'),
    jsonObject(data['card']),
    data.record('detail'),
  );
  String get searchable => [
    title,
    summary,
    publisher,
    author,
    ...card.strings('tags'),
    for (final block in blocks) block.str('text'),
  ].join(' ').toLowerCase();

  Story attach(Json data) {
    if (id != data['id'] || revision != data.positive('revision')) {
      throw const FormatException('详情修订不匹配');
    }
    final refs = data.objects('references', required: true);
    if (kind == 'brief' && refs.isEmpty) throw const FormatException('缺少报道出处');
    for (final entry in refs) {
      _validateReference(entry);
    }
    final blocks = data.objects('blocks', required: true);
    for (final block in blocks) {
      block.require('type');
      if (block.containsKey('url')) requireWeb(block.require('url'));
    }
    final nodes = data.objects('timeline');
    final seen = <String>{};
    for (final node in nodes) {
      if (!seen.add(identifier(node.require('id'))) ||
          node.positive('revision') > revision) {
        throw const FormatException('时间线节点无效');
      }
      node.requiredTime('at');
      node.require('title');
      node.require('text');
      for (final ref in node.objects('references', required: true)) {
        _validateReference(ref);
      }
    }
    return withDetail(data);
  }

  static void _validateReference(Json ref) {
    ref.require('publisher');
    requireWeb(ref.require('url'));
    ref.requiredTime('published_at');
  }
}

class Deal {
  const Deal(this.data);
  final Json data;
  String get category => data.str('category');
  String get quota => data.str('quota');
  String get cycle => data.str('cycle');
  String get conditions => data.str('conditions');
  DateTime? get verified => data.time('verified_at');
  DateTime? get ends => data.time('ends_at');
  DateTime? get valid => data.time('valid_until');
  bool get isApi =>
      data.strings('protocols').isNotEmpty ||
      data.strings('capabilities').contains('api');
  String get price {
    final minor = data['price_minor'];
    if (minor is! int) return '价格待核实';
    if (minor == 0) return '免费';
    return '${data.str('currency')} ${(minor / 100).toStringAsFixed(2)}';
  }

  String get payment => switch (data['payment_required']) {
    true => '需绑卡',
    false => '无需绑卡',
    _ => '绑卡待核实',
  };
  String get renewal => switch (data['auto_renew']) {
    true => '自动续费',
    false => '不自动续费',
    _ => '续费待核实',
  };
  String status(DateTime now) {
    if (data.str('status') == 'expired' ||
        (ends != null && !now.isBefore(ends!))) {
      return '已失效';
    }
    if (data.str('status') == 'paused') return '暂停收录';
    if (data.str('status') == 'changed') return '条件变更';
    if (data.str('status') != 'verified' ||
        verified == null ||
        now.isBefore(verified!) ||
        valid == null ||
        !now.isBefore(valid!) ||
        webUri(data.str('claim_url')) == null) {
      return '待复核';
    }
    return '已核实';
  }

  Uri? destination(DateTime now) =>
      status(now) == '已核实' ? webUri(data.str('claim_url')) : null;
  void validate() {
    for (final name in [
      'price_minor',
      'payment_required',
      'auto_renew',
      'verified_at',
      'ends_at',
      'claim_url',
    ]) {
      if (!data.containsKey(name)) throw FormatException('福利缺少字段：$name');
    }
    for (final name in [
      'conditions',
      'region',
      'platform',
      'currency',
      'status',
    ]) {
      data.require(name);
    }
    final price = data['price_minor'];
    if (price != null && (price is! int || price < 0)) {
      throw const FormatException('福利价格无效');
    }
    for (final key in ['payment_required', 'auto_renew']) {
      if (data[key] != null && data[key] is! bool) {
        throw const FormatException('费用条件不明确');
      }
    }
    data.requiredTime('valid_until');
    if (data['verified_at'] != null || data['status'] == 'verified') {
      data.requiredTime('verified_at');
    }
    if (data['ends_at'] != null) data.requiredTime('ends_at');
    if (data['claim_url'] != null || data['status'] == 'verified') {
      requireWeb(data.require('claim_url'));
    }
    for (final key in ['history', 'compatibility']) {
      data.objects(key);
    }
  }
}

class Edition {
  const Edition(
    this.space,
    this.manifest,
    this.data,
    this.stories,
    this.removed,
    this.skipped,
  );
  final String space;
  final IssueManifest manifest;
  final Json data;
  final List<Story> stories;
  final Set<String> removed;
  final int skipped;
  Json get home => data.record('home');
  List<Json> get channels => home.objects('channels');
  List<Json> get messages => home.objects('messages');
  int get sequence => manifest.sequence;
  factory Edition.parse(
    Json data, {
    required String space,
    required Uri origin,
    int previous = 0,
    Set<String> knownRemoved = const {},
    bool requireDetails = false,
  }) {
    final manifest = IssueManifest.parse(
      origin,
      jsonObject(data['manifest']),
      previous: previous,
    );
    final tombstones = manifest.tombstones(jsonObject(data['withdrawals']));
    final removed = {
      ...knownRemoved,
      for (final row in tombstones) row.str('id'),
    };
    final home = jsonObject(data['home']);
    if (home.positive('sequence') != manifest.sequence) {
      throw const FormatException('首页批次不一致');
    }
    identifier(home.require('edition_id'));
    if (!home.containsKey('previous') ||
        (home['previous'] != null &&
            !RegExp(
              r'^/v1/releases/[1-9][0-9]*/home\.json$',
            ).hasMatch(home.str('previous')))) {
      throw const FormatException('往期地址不受信任');
    }
    final channelIds = <String>{};
    for (final row in home.objects('channels', required: true)) {
      if (!channelIds.add(identifier(row.require('id')))) {
        throw const FormatException('栏目重复');
      }
      row.require('title');
    }
    final cards = <Json>[];
    final stories = <Story>[];
    final seen = <String>{};
    final details = data.record('details');
    final kept = <String, dynamic>{};
    var skipped = 0;
    for (final card in home.objects('items', required: true)) {
      final id = identifier(card.require('id'));
      if (!seen.add(id)) throw const FormatException('一期中有相同标识的文章');
      if (removed.contains(id)) continue;
      final kind = card.require('kind');
      if (!cardKinds.contains(kind)) {
        skipped++;
        continue;
      }
      card.positive('revision');
      card.require('title');
      card.require('publisher');
      if (!channelIds.contains(card.require('channel')) ||
          card['ai_assisted'] is! bool) {
        throw const FormatException('栏目或来源标记有误');
      }
      card.requiredTime('published_at');
      card.requiredTime('updated_at');
      requireWeb(card.require('url'));
      if (kind == 'original' || kind == 'opinion') {
        identifier(card.require('author_id'));
        card.require('byline');
      }
      if (kind == 'notice') {
        card.require('scope');
        card.requiredTime('starts_at');
        card.requiredTime('ends_at');
      }
      var story = Story(space, card);
      if (story.isDeal) story.deal.validate();
      if (details.containsKey(id) || requireDetails) {
        story = story.attach(jsonObject(details[id], '详情'));
        kept[id] = story.detail;
      }
      cards.add(card);
      stories.add(story);
    }
    home.objects('placements', required: true);
    final messages = home
        .objects('messages')
        .where((row) => !removed.contains(row.str('item_id')))
        .toList();
    final clean = <String, dynamic>{
      ...data,
      'home': <String, dynamic>{...home, 'items': cards, 'messages': messages},
      'details': kept,
    };
    return Edition(space, manifest, clean, stories, removed, skipped);
  }
  Story? lead(
    DateTime now,
    Iterable<Story> visible, {
    String slot = 'home_lead',
  }) {
    final places = home
        .objects('placements')
        .where((row) => row.str('slot') == slot && row.active(now));
    if (places.length != 1) return null;
    return visible
        .where((story) => story.id == places.single.str('item_id'))
        .firstOrNull;
  }

  String encode() => jsonEncode(data);
}
