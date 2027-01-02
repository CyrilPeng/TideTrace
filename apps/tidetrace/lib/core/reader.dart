import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'config.dart';
import 'edition.dart';
import 'network.dart';
import 'notifications.dart';
import 'notifications_platform.dart';
import 'official.dart';
import 'store.dart';
import 'values.dart';
import '../feeds/feed_service.dart';

final readerProvider = ChangeNotifierProvider<ReaderModel>((ref) {
  throw StateError('阅读器尚未初始化');
});

const readerCollections = {
  'saved': '收藏',
  'later': '稍后读',
  'history': '阅读历史',
  'offline': '离线阅读',
  'following': '我的关注',
  'claims': '已领取',
};

bool sameReadingCard(Story left, Story right) =>
    left.key == right.key &&
    const DeepCollectionEquality().equals(left.card, right.card);

Story _withoutClaim(Story story) {
  if (!story.isDeal) return story;
  final deal = story.deal.data;
  return Story(story.space, {
    ...story.card,
    'deal': {
      ...deal,
      'claim_url': null,
      if (deal['status'] == 'verified') 'status': 'pending',
    },
  }, story.detail);
}

typedef ReadingContent = ({Story story, Story current});

class ReaderModel extends ChangeNotifier {
  ReaderModel(
    this.store,
    this.transport,
    this.config, {
    DateTime Function()? clock,
    ReminderBackend? reminderBackend,
  }) : now = clock ?? DateTime.now,
       reminders = ReminderController(
         store,
         reminderBackend ?? SystemReminderBackend(),
         clock: clock,
       );

  final LocalStore store;
  final Transport transport;
  late final ReadingService service = ReadingService(
    store,
    transport,
    onRemindersRemoved: reminders.cancelWithdrawn,
    onWithdrawn: (space, entries) async {
      if (entries.any((row) => !has('gone/$space', row.str('id')))) {
        await _serialize(reload);
      }
    },
  );
  late final FeedService feeds = FeedService(store, transport);
  final ReaderConfig config;
  final DateTime Function() now;
  final ReminderController reminders;
  Future<Story> Function(Story)? sourceDetail;
  final _records = <String, Map<String, Json>>{};
  final _editions = <String, Edition>{};
  final _refreshing = <String>{};
  final _failures = <String, String>{};
  bool _closed = false;
  Future<void> _queue = Future.value();
  Timer? _timer;

  String get primary => config.sample ? sampleSpace : officialSpace;
  bool get demo => config.sample || issue?.home.flag('demo') == true;
  Edition? get issue => _editions[primary];
  Edition? edition(String space) => _editions[space];
  Json get settings => record('settings', 'reader') ?? const {};
  QuietHours get quietHours => QuietHours.fromSettings(settings);
  bool get startPrivate => settings.str('start') == 'subscriptions';
  bool get autoRefresh => settings.flag('refresh', true);
  int get initialTab => startPrivate ? 1 : 0;
  bool loading(String space) => _refreshing.contains(space);
  String? failure(String space) => _failures[space];
  bool isSample(Story story) =>
      story.isDemo || edition(story.space)?.home.flag('demo') == true;
  Map<String, Json> entries(String bucket) => _records[bucket] ?? const {};
  Json? record(String bucket, String id) => entries(bucket)[id];
  bool has(String bucket, String id) => record(bucket, id) != null;
  bool gone(String key) {
    final parts = key.split(':');
    return has('gone/${parts.first}', parts.last) ||
        (edition(parts.first)?.removed.contains(parts.last) ?? false);
  }

  Story? published(Story story) => edition(
    story.space,
  )?.stories.firstWhereOrNull((entry) => entry.id == story.id);

  bool read(Story story) {
    final revision = record('seen', story.key)?.integer('revision') ?? 0;
    return story.isDeal
        ? revision == story.revision
        : revision >= story.revision;
  }

  List<Story> get visible =>
      issue?.stories
          .where(
            (story) =>
                !gone(story.key) &&
                !settings.strings('hidden').contains(story.channel) &&
                (story.kind != 'notice' || story.card.active(now())),
          )
          .toList() ??
      [];
  List<Json> get messages =>
      issue?.messages.where((entry) => entry.active(now())).toList() ?? [];
  int get unreadMessages => messages
      .where(
        (entry) =>
            !has('readMessages', entry.str('id')) &&
            !settings.strings('muted').contains(entry.str('category')),
      )
      .length;
  Json? get banner => messages
      .where(
        (entry) =>
            entry.str('category') == 'announcement' &&
            entry.flag('banner') &&
            !settings.strings('muted').contains('announcement') &&
            !has('dismissed', entry.str('id')),
      )
      .firstOrNull;

  void _emit() {
    if (!_closed) notifyListeners();
  }

  static const _smallBuckets = {
    'settings',
    'connections',
    'saved',
    'later',
    'history',
    'following',
    'claims',
    'seen',
    'progress',
    'alert',
    'reminders',
    'readMessages',
    'dismissed',
    'providers',
    'feeds',
    'feedStates',
    'feedErrors',
  };

  Future<void> initialize({String? sample, bool timers = true}) async {
    await store.ready();
    final demoData = config.sample
        ? await store.get('editions', sampleSpace)
        : null;
    if (config.sample && demoData == null) {
      final data = readObject(
        sample ?? await rootBundle.loadString('assets/sample/edition.json'),
      );
      final initial = Edition.parse(
        data,
        space: sampleSpace,
        origin: config.readingOrigin,
        requireDetails: true,
      );
      if (!initial.home.flag('demo')) throw const FormatException('内置样刊缺少演示标识');
      await store.commitEdition(initial);
    }
    await reload();
    await reminders.initialize();
    await reminders.reschedule(_editions.values, settings, entries('claims'));
    await reminders.setBackgroundEnabled(entries('reminders').isNotEmpty);
    if (timers) {
      _timer = Timer.periodic(const Duration(minutes: 1), (tick) => _emit());
    }
  }

  Future<void> reload() async {
    for (final bucket in _smallBuckets) {
      _records[bucket] = await store.list(bucket);
    }
    _records['offline'] = {
      for (final id in await store.ids('offline')) id: const {},
    };
    _editions.clear();
    for (final space in [primary, ...entries('providers').keys]) {
      await _loadSpace(space);
    }
    _emit();
  }

  Uri originFor(String space) {
    if (space == primary) return config.readingOrigin;
    final provider = record('providers', space);
    if (provider == null) throw const UserProblem('服务已移除');
    return serverOrigin(provider.str('origin'), local: true);
  }

  Future<void> _loadSpace(String space) async {
    _records['gone/$space'] = await store.list('gone/$space');
    final snapshot = await store.get('editions', space);
    if (snapshot == null) return;
    try {
      _editions[space] = Edition.parse(
        snapshot,
        space: space,
        origin: originFor(space),
        knownRemoved: entries('gone/$space').keys.toSet(),
      );
    } on FormatException {
      _failures[space] = '本地快照格式不兼容，请联网重试';
    }
  }

  Future<void> refresh({String? space, bool automatic = false}) async {
    final channel = space ?? primary;
    if (_closed ||
        (automatic && (!autoRefresh || channel != primary)) ||
        !_refreshing.add(channel)) {
      return;
    }
    var refreshed = false;
    _failures.remove(channel);
    _emit();
    try {
      if (channel != sampleSpace) {
        await service.refresh(channel, originFor(channel));
      }
      refreshed = true;
    } catch (error) {
      if (!automatic || autoRefresh) _failures[channel] = publicError(error);
    } finally {
      _refreshing.remove(channel);
      if (!_closed) {
        try {
          await _serialize(reload);
        } catch (_) {
          _failures[channel] = '读取本地内容失败，请检查存储空间';
          _emit();
        }
      }
    }
    if (refreshed && !_closed) {
      await _serialize(() async {
        final current = edition(channel);
        if (current != null) {
          await reminders.synchronize(
            current,
            entries('reminders'),
            settings,
            entries('claims'),
          );
        }
        await _reloadReminders();
        await reminders.setBackgroundEnabled(entries('reminders').isNotEmpty);
      });
    }
  }

  Future<void> _reloadReminders() async {
    _records['reminders'] = await store.list('reminders');
    _emit();
  }

  Future<void> setReminder(Story story, bool enabled) => _serialize(() async {
    if (enabled) {
      if (!has('following', story.key)) {
        throw const UserProblem('请先关注此资源，再开启变化提醒');
      }
      await reminders.enable(story, quietHours);
    } else {
      await reminders.disable(story.key);
    }
    await _reloadReminders();
    await reminders.setBackgroundEnabled(entries('reminders').isNotEmpty);
  });

  Future<void> refreshSubscriptions() async {
    if (_closed || !_refreshing.add('subscriptions')) return;
    _emit();
    var succeeded = 0;
    var failed = 0;
    try {
      for (final entry in entries('feeds').entries) {
        try {
          await feeds.refresh(entry.value);
          await store.put('feedErrors', entry.key, null);
          succeeded++;
        } catch (error) {
          failed++;
          await store.put('feedErrors', entry.key, {
            'message': publicError(error),
          });
        }
      }
      await _serialize(reload);
    } finally {
      _refreshing.remove('subscriptions');
      _emit();
    }
    if (failed > 0) {
      throw UserProblem('已更新 $succeeded 个来源，$failed 个来源失败，可单独重试');
    }
  }

  Future<void> removeFeed(String id) => _serialize(() async {
    await _write([
      Mutation.remove('feeds', id),
      Mutation.remove('feedStates', id),
      Mutation.remove('feedErrors', id),
    ]);
  });

  Future<Story?> lookup(String key, {bool offline = false}) async {
    if (gone(key)) return null;
    if (offline) return (await offlineReading(key))?.story;
    for (final bucket in [
      'articles',
      'offline',
      'saved',
      'later',
      'following',
      'history',
      'claims',
    ]) {
      final data = await store.get(bucket, key);
      if (data != null && data['card'] is Json && !gone(key)) {
        final story = Story.restore(data);
        if (bucket != 'articles' && story.isDeal) {
          return published(story) ?? _withoutClaim(story);
        }
        return story;
      }
    }
    return null;
  }

  Future<ReadingContent?> offlineReading(String key) async {
    if (gone(key)) return null;
    final row = await store.get('offline', key);
    if (row == null) return null;
    final copy = Story.restore(row);
    final current =
        await service.cachedArticle(copy) ??
        published(copy) ??
        _withoutClaim(copy);
    if (gone(key) ||
        !copy.canSaveOffline ||
        !current.card.flag('allow_offline', true)) {
      return null;
    }
    return (
      story: current.revision == copy.revision
          ? current.withDetail(copy.detail)
          : _withoutClaim(copy),
      current: current,
    );
  }

  Future<void> verifyDeal(Story expected) async {
    try {
      final current = await service.cachedArticle(expected);
      if (current == null ||
          !current.isDeal ||
          gone(expected.key) ||
          !sameReadingCard(expected, current)) {
        throw const UserProblem('福利条件已改变，请重新核实');
      }
    } on UserProblem {
      await _serialize(reload);
      rethrow;
    }
  }

  Future<Story> detail(Story story) async {
    if (gone(story.key)) throw const UserProblem('来源已撤回此内容');
    if (story.isPrivate) {
      if (story.space.startsWith('source-') &&
          !story.hasDetail &&
          sourceDetail != null) {
        return sourceDetail!(story);
      }
      return story;
    }
    try {
      return await service.read(story, originFor(story.space));
    } catch (_) {
      if (!gone(story.key) &&
          await store.get('gone/${story.space}', story.id) != null) {
        await _serialize(reload);
      }
      rethrow;
    }
  }

  Future<void> _serialize(Future<void> Function() task) {
    final next = _queue.then((_) async {
      if (_closed) return;
      await task();
    });
    _queue = next.catchError((Object _) {});
    return next;
  }

  Future<void> _write(List<Mutation> changes) async {
    await store.apply(changes);
    for (final update in changes) {
      if (!_records.containsKey(update.bucket)) continue;
      final bucket = _records[update.bucket]!;
      if (update.value == null) {
        bucket.remove(update.id);
      } else {
        bucket[update.id] = update.bucket == 'offline'
            ? const {}
            : update.value!;
      }
    }
    _emit();
  }

  Future<void> write(List<Mutation> changes) =>
      _serialize(() => _write(changes));
  Future<void> put(String bucket, String key, Json? data) =>
      write([Mutation(bucket, key, data)]);
  Future<void> configure(Json fields) => _serialize(() async {
    final next = await store.transaction(() async {
      final current = await store.get('settings', 'reader');
      final updated = {...?current, ...fields};
      await store.put('settings', 'reader', updated);
      return updated;
    });
    _records['settings']?['reader'] = next;
    _emit();
    if (fields['refresh'] == false) service.cancel(primary);
    if (fields.containsKey('quietStart') || fields.containsKey('quietEnd')) {
      await reminders.reschedule(_editions.values, settings, entries('claims'));
    }
  });

  Json savedData(Story story) => {
    ...story.metadata.toJson(),
    'at': stamp(now()),
  };
  Future<void> toggle(String bucket, Story story) => _serialize(() async {
    if (!readerCollections.containsKey(bucket)) {
      throw const UserProblem('此处不支持这项操作');
    }
    final selected = has(bucket, story.key);
    if (!selected && gone(story.key)) throw const UserProblem('来源已撤回此内容');
    if (!selected && bucket == 'offline' && !story.canSaveOffline) {
      throw const UserProblem('这篇文章不支持离线保存');
    }
    await _write([
      Mutation(
        bucket,
        story.key,
        selected
            ? null
            : bucket == 'offline'
            ? story.toJson()
            : savedData(story),
      ),
    ]);
    if (bucket == 'following' && selected) {
      await reminders.disable(story.key);
      await _reloadReminders();
      await reminders.setBackgroundEnabled(entries('reminders').isNotEmpty);
    }
    if (bucket == 'claims' && has('reminders', story.key)) {
      await reminders.scheduleDeadline(story, quietHours, !selected);
    }
  });

  Future<void> viewed(Story story) => _serialize(() async {
    if (gone(story.key)) return;
    final prior = record('seen', story.key)?.integer('revision') ?? 0;
    if (story.isDeal) {
      final current = published(story);
      if (current != null && !sameReadingCard(story, current)) return;
    } else if (prior > story.revision) {
      return;
    }
    await _write([
      Mutation('seen', story.key, {
        'revision': story.revision,
        'at': stamp(now()),
      }),
      if (settings.flag('history', true))
        Mutation('history', story.key, savedData(story)),
    ]);
  });

  Future<void> clear(String bucket) => _serialize(
    () => _write([
      for (final id in entries(bucket).keys) Mutation.remove(bucket, id),
    ]),
  );

  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    reminders.close();
    transport.dispose();
    unawaited(_queue.then((_) => store.close()));
    super.dispose();
  }
}
