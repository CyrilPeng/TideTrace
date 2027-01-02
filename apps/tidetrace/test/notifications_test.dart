import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/app.dart';
import 'package:tidetrace/core/config.dart';
import 'package:tidetrace/core/edition.dart';
import 'package:tidetrace/core/network.dart';
import 'package:tidetrace/core/notifications.dart';
import 'package:tidetrace/core/notifications_platform.dart';
import 'package:tidetrace/core/reader.dart';
import 'package:tidetrace/core/store.dart';
import 'package:tidetrace/core/values.dart';
import 'package:tidetrace/extensions/extension_controller.dart';
import 'package:tidetrace/sources/source_controller.dart';

import 'edition_test.dart' show sample;

class FakeReminderBackend implements ReminderBackend {
  final _opens = StreamController<NotificationTarget>.broadcast();
  final shown = <Story>[];
  final visible = <String>{};
  Future<void> Function()? beforeShow;
  final scheduled = <String, DateTime>{};
  final cancelled = <String>[];
  final background = <bool>[];
  NotificationTarget? pending;
  bool granted = true;

  @override
  Stream<NotificationTarget> get opens => _opens.stream;

  @override
  NotificationTarget? takePendingOpen() {
    final result = pending;
    pending = null;
    return result;
  }

  void open(NotificationTarget target) => _opens.add(target);

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> requestPermission() async => granted;

  @override
  Future<void> showChange(Story story) async {
    shown.add(story);
    await beforeShow?.call();
    visible.add(story.key);
  }

  @override
  Future<void> scheduleDeadline(Story story, DateTime date) async {
    scheduled[story.key] = date;
  }

  @override
  Future<void> cancelDeadline(String key) async {
    scheduled.remove(key);
  }

  @override
  Future<void> cancel(String key) async {
    cancelled.add(key);
    visible.remove(key);
    scheduled.remove(key);
  }

  @override
  Future<void> setBackgroundEnabled(bool enabled) async {
    background.add(enabled);
  }

  @override
  void close() => unawaited(_opens.close());
}

class EditionTransport implements Transport {
  EditionTransport(this.data);

  Json data;
  int? detailsStatus;

  @override
  Future<Download> fetch(
    Uri address, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Object? body,
    int limit = 4 * 1024 * 1024,
    CancelToken? cancel,
  }) async {
    final Json result;
    if (address.path == '/v1/manifest.json') {
      result = data.record('manifest');
    } else if (address.path.endsWith('/home.json')) {
      result = data.record('home');
    } else if (address.path.endsWith('/withdrawals.json')) {
      result = data.record('withdrawals');
    } else if (address.path.startsWith('/v1/items/') && detailsStatus != null) {
      return Download(detailsStatus!, utf8.encode('{}'));
    } else {
      throw StateError('Unexpected address: $address');
    }
    return Download(200, utf8.encode(jsonEncode(result)));
  }

  @override
  void dispose() {}
}

Json advancedEdition(Json source, String id) {
  final result = jsonObject(jsonDecode(jsonEncode(source)));
  final manifest = result.record('manifest');
  final sequence = manifest.integer('sequence') + 1;
  manifest['sequence'] = sequence;
  manifest['generated_at'] = '2027-01-02T09:00:00Z';
  manifest['home'] = '/v1/releases/$sequence/home.json';
  manifest['withdrawals'] = '/v1/releases/$sequence/withdrawals.json';
  result.record('withdrawals')['sequence'] = sequence;
  final home = result.record('home');
  home['sequence'] = sequence;
  final card = home.objects('items').firstWhere((item) => item['id'] == id);
  card['revision'] = card.integer('revision') + 1;
  card['updated_at'] = '2027-01-02T10:00:00Z';
  return result;
}

Future<(ReaderModel, FakeReminderBackend, EditionTransport, Story)>
reminderFixture({bool enabled = true}) async {
  final origin = Uri.parse('https://api.tidetrace.example');
  final store = LocalStore.memory();
  final initial = Edition.parse(
    sample(),
    space: officialSpace,
    origin: origin,
    requireDetails: true,
  );
  await store.commitEdition(initial);
  final story = initial.stories.firstWhere((entry) => entry.id == 'paper');
  await store.put('following', story.key, const {});
  final backend = FakeReminderBackend();
  final transport = EditionTransport(sample());
  final model = ReaderModel(
    store,
    transport,
    ReaderConfig(api: origin),
    clock: () => DateTime.utc(2027, 1, 1, 12),
    reminderBackend: backend,
  );
  addTearDown(model.dispose);
  await model.initialize(timers: false);
  await model.configure({'quietStart': 0, 'quietEnd': 0});
  if (enabled) await model.setReminder(story, true);
  return (model, backend, transport, story);
}

Future<
  (ReaderModel, FakeReminderBackend, ExtensionController, SourceController)
>
appFixture() async {
  final store = LocalStore.memory();
  final backend = FakeReminderBackend();
  final transport = EditionTransport(sample());
  final model = ReaderModel(
    store,
    transport,
    const ReaderConfig(),
    reminderBackend: backend,
  );
  addTearDown(model.dispose);
  await model.initialize(sample: jsonEncode(sample()), timers: false);
  final extensions = await ExtensionController.load(store, transport, null);
  final sources = await SourceController.load(store, transport);
  return (model, backend, extensions, sources);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('quiet hours handle overnight, daytime and disabled ranges', () {
    final overnight = const QuietHours(22 * 60, 7 * 60);
    expect(overnight.contains(DateTime(2027, 1, 1, 23)), isTrue);
    expect(overnight.contains(DateTime(2027, 1, 1, 12)), isFalse);
    expect(overnight.contains(DateTime(2027, 1, 1, 6)), isTrue);
    expect(
      overnight.allowAt(DateTime(2027, 1, 1, 23)),
      DateTime(2027, 1, 2, 7),
    );
    expect(overnight.allowAt(DateTime(2027, 1, 1, 6)), DateTime(2027, 1, 1, 7));
    expect(
      const QuietHours(8 * 60, 17 * 60).allowAt(DateTime(2027, 1, 1, 10)),
      DateTime(2027, 1, 1, 17),
    );
    expect(const QuietHours(0, 0).contains(DateTime(2027, 1, 1, 23)), isFalse);
  });

  test('content refresh notifies only a newer revision once', () async {
    final (model, backend, transport, story) = await reminderFixture();
    expect(model.record('reminders', story.key)?.integer('revision'), 2);
    expect(backend.scheduled[story.key], isNotNull);

    transport.data = advancedEdition(transport.data, story.id);
    await model.refresh();
    expect(backend.shown.map((entry) => entry.revision), [3]);
    expect(model.record('reminders', story.key)?.integer('revision'), 3);
    final target = parseNotificationPayload(
      notificationPayload(backend.shown.single),
    );
    expect(target, NotificationTarget(officialSpace, story.id));
    expect(target?.location, '/reader/official/paper');

    await model.refresh();
    expect(backend.shown, hasLength(1));
  });

  test(
    'quiet hours defer delivery and disabling a reminder cancels it',
    () async {
      final (model, backend, transport, story) = await reminderFixture();
      await model.configure({'quietStart': 0, 'quietEnd': 1439});
      transport.data = advancedEdition(transport.data, story.id);
      await model.refresh();
      expect(backend.shown, isEmpty);
      expect(model.record('reminders', story.key)?.integer('revision'), 2);

      await model.configure({'quietStart': 0, 'quietEnd': 0});
      await model.refresh();
      expect(backend.shown, hasLength(1));
      await model.setReminder(story, false);
      transport.data = advancedEdition(transport.data, story.id);
      await model.refresh();
      expect(backend.shown, hasLength(1));
      expect(backend.cancelled, contains(story.key));
      expect(backend.background.last, isFalse);
    },
  );

  test(
    'unfollowing cancels reminders and claiming cancels only the deadline',
    () async {
      final (model, backend, transport, story) = await reminderFixture();
      await model.toggle('claims', story);
      expect(backend.scheduled[story.key], isNull);
      expect(model.has('reminders', story.key), isTrue);

      transport.data = advancedEdition(transport.data, story.id);
      await model.refresh();
      expect(backend.shown, hasLength(1));
      expect(backend.scheduled[story.key], isNull);
      await model.toggle('following', story);
      expect(model.has('reminders', story.key), isFalse);
      expect(backend.cancelled, contains(story.key));
    },
  );

  test('claiming before enabling keeps only change reminders', () async {
    final (model, backend, transport, story) = await reminderFixture(
      enabled: false,
    );
    await model.toggle('claims', story);
    await model.setReminder(story, true);
    expect(backend.scheduled, isEmpty);
    transport.data = advancedEdition(transport.data, story.id);
    await model.refresh();
    expect(backend.shown.single.revision, 3);
  });

  test(
    'an early pause cancels the deadline without losing the follow',
    () async {
      final (model, backend, transport, story) = await reminderFixture();
      expect(backend.scheduled, contains(story.key));
      transport.data = advancedEdition(transport.data, 'signal');
      final card = transport.data
          .record('home')
          .objects('items')
          .firstWhere((row) => row['id'] == story.id);
      card.record('deal').addAll({'status': 'paused', 'claim_url': null});
      await model.refresh();
      expect(model.failure(officialSpace), isNull);
      expect(backend.scheduled, isEmpty);
      expect(model.has('following', story.key), isTrue);
      expect(model.has('reminders', story.key), isTrue);
      await model.setReminder(story, false);
      await model.setReminder(story, true);
      expect(backend.scheduled, isEmpty);
      transport.data = advancedEdition(transport.data, 'signal');
      transport.data
              .record('home')
              .objects('items')
              .firstWhere((row) => row['id'] == story.id)['deal'] =
          story.deal.data;
      await model.refresh();
      expect(backend.scheduled, contains(story.key));
    },
  );

  test('deadline must still be verified after quiet hours', () async {
    final (model, _, _, story) = await reminderFixture();
    final proposed = story.deal.ends!.subtract(deadlineLead);
    final limited = Story(story.space, {
      ...story.card,
      'deal': {
        ...story.deal.data,
        'valid_until': stamp(proposed.add(const Duration(minutes: 15))),
      },
    });
    final local = proposed.toLocal();
    final start = local.hour * 60 + local.minute;
    final quiet = QuietHours(start, (start + 30) % 1440);
    expect(const QuietHours(0, 0).deadlineFor(limited, model.now()), proposed);
    expect(quiet.deadlineFor(limited, model.now()), isNull);
  });

  test('withdrawal cancels notifications even if the home fails', () async {
    final (model, backend, transport, story) = await reminderFixture();
    transport.data.record('withdrawals')['entries'] = [
      {'id': story.id, 'revision': 3, 'reason': '已撤回'},
    ];
    transport.data.record('home')['sequence'] = 0;
    await model.refresh();
    expect(model.failure(officialSpace), isNotNull);
    expect(model.has('reminders', story.key), isFalse);
    expect(backend.cancelled, [story.key]);
    expect(backend.scheduled, isEmpty);
  });

  test('detail 404 keeps the reminder and 410 cancels it', () async {
    final (model, backend, transport, story) = await reminderFixture();
    await model.store.put('articles', story.key, story.metadata.toJson());
    transport.detailsStatus = 404;
    await expectLater(
      model.detail(story.metadata),
      throwsA(isA<UserProblem>()),
    );
    expect(backend.cancelled, isEmpty);
    expect(backend.scheduled, contains(story.key));
    transport.detailsStatus = 410;
    await expectLater(
      model.detail(story.metadata),
      throwsA(isA<UserProblem>()),
    );
    expect(model.has('reminders', story.key), isFalse);
    expect(backend.cancelled, [story.key]);
    expect(backend.scheduled, isEmpty);
  });

  test('missing from one home keeps follow, deadline and revision', () async {
    final (model, backend, transport, story) = await reminderFixture();
    final next = advancedEdition(transport.data, 'signal');
    final home = next.record('home');
    home['items'] = home
        .objects('items')
        .where((card) => card['id'] != story.id)
        .toList();
    transport.data = next;
    await model.refresh();
    expect(model.issue!.sequence, 43);
    expect(model.has('following', story.key), isTrue);
    expect(model.record('reminders', story.key)?.integer('revision'), 2);
    expect(backend.scheduled, contains(story.key));
    expect(backend.cancelled, isEmpty);
    transport.data = advancedEdition(
      advancedEdition(sample(), 'signal'),
      story.id,
    );
    await model.refresh();
    expect(backend.shown.single.revision, 3);
  });

  test('concurrent refreshes respect cancellation and deduplicate', () async {
    final (model, backend, transport, story) = await reminderFixture();
    final background = ReminderController(
      model.store,
      backend,
      clock: model.now,
    );
    transport.data = advancedEdition(transport.data, story.id);
    final edition = await model.service.refresh(
      officialSpace,
      model.config.readingOrigin,
    );
    final entered = Completer<void>();
    final release = Completer<void>();
    backend.beforeShow = () async {
      if (!entered.isCompleted) entered.complete();
      await release.future;
    };
    final pending = background.synchronize(
      edition,
      model.entries('reminders'),
      model.settings,
      model.entries('claims'),
    );
    try {
      await entered.future.timeout(const Duration(seconds: 3));
      await model.refresh().timeout(const Duration(seconds: 3));
      expect(backend.shown, hasLength(1));
      await model.setReminder(story, false).timeout(const Duration(seconds: 3));
    } finally {
      release.complete();
      await pending;
    }
    expect(await model.store.get('reminders', story.key), isNull);
    expect(backend.visible, isEmpty);
    expect(backend.scheduled, isEmpty);
  });

  test('a failed change notification can be retried', () async {
    final (model, backend, transport, story) = await reminderFixture();
    transport.data = advancedEdition(transport.data, story.id);
    backend.beforeShow = () async => throw StateError('unavailable');
    await model.refresh();
    expect(model.record('reminders', story.key)?.integer('revision'), 2);
    backend.beforeShow = null;
    await model.refresh();
    expect(backend.visible, contains(story.key));
    expect(model.record('reminders', story.key)?.integer('revision'), 3);
  });

  test('permission denial preserves reading and following state', () async {
    final origin = Uri.parse('https://api.tidetrace.example');
    final store = LocalStore.memory();
    final initial = Edition.parse(
      sample(),
      space: officialSpace,
      origin: origin,
      requireDetails: true,
    );
    await store.commitEdition(initial);
    final story = initial.stories.firstWhere((entry) => entry.id == 'paper');
    await store.put('following', story.key, const {});
    final backend = FakeReminderBackend()..granted = false;
    final model = ReaderModel(
      store,
      EditionTransport(sample()),
      ReaderConfig(api: origin),
      reminderBackend: backend,
    );
    addTearDown(model.dispose);
    await model.initialize(timers: false);
    await expectLater(
      model.setReminder(story, true),
      throwsA(isA<UserProblem>()),
    );
    expect(model.has('following', story.key), isTrue);
    expect(model.has('reminders', story.key), isFalse);
    expect(model.issue?.stories, isNotEmpty);
  });

  test('custom and verified https links accept only known content routes', () {
    final config = ReaderConfig(site: Uri.parse('https://tidetrace.example'));
    expect(
      config.linkedItem(Uri.parse('tidetrace://article/signal')),
      'signal',
    );
    expect(
      config.linkedItem(Uri.parse('https://tidetrace.example/deals/paper')),
      'paper',
    );
    expect(
      config.linkedItem(Uri.parse('https://tidetrace.example/event/signal')),
      'signal',
    );
    expect(
      config.linkedItem(Uri.parse('https://tidetrace.example/event/signal/')),
      'signal',
    );
    expect(config.linkedItem(Uri.parse('tidetrace://deals/paper/')), 'paper');
    for (final address in [
      'https://tidetrace.example/event/signal//',
      'https:/event/signal',
      'https:///deals/paper',
      'https://other.example/deals/paper',
      'https://tidetrace.example/deals/paper?token=secret',
      'https://tidetrace.example/settings',
      'tidetrace://article/not/valid',
    ]) {
      expect(config.linkedItem(Uri.parse(address)), isNull, reason: address);
    }
  });

  test(
    'background refresh only selects origins with active reminders',
    () async {
      final store = LocalStore.memory();
      addTearDown(store.close);
      await store.put('providers', 'self-test', {
        'origin': 'https://self.example',
      });
      final config = ReaderConfig(api: Uri.parse('https://official.example'));
      final selected = await backgroundReminderOrigins(store, config, {
        'self-test:paper': const {'revision': 2},
        'feed-private:paper': const {'revision': 2},
      });
      expect(selected, {'self-test': Uri.parse('https://self.example')});
      expect(selected.containsKey(officialSpace), isFalse);

      final withOfficial = await backgroundReminderOrigins(store, config, {
        'self-test:paper': const {'revision': 2},
        'official:paper': const {'revision': 2},
      });
      expect(withOfficial.keys, unorderedEquals(['self-test', officialSpace]));
      expect(
        withOfficial[officialSpace],
        Uri.parse('https://official.example'),
      );
      expect(
        await backgroundReminderOrigins(store, const ReaderConfig(), {
          'sample:paper': const {'revision': 2},
        }),
        isEmpty,
      );
      expect(
        await backgroundReminderOrigins(store, const ReaderConfig(), {
          'self-test:paper': const {'revision': 2},
        }),
        {'self-test': Uri.parse('https://self.example')},
      );
    },
  );

  testWidgets('a pending notification launch opens its content', (
    tester,
  ) async {
    final (model, backend, extensions, sources) = await appFixture();
    backend.pending = const NotificationTarget(sampleSpace, 'paper');
    await tester.pumpWidget(
      TideApp(model: model, extensions: extensions, sources: sources),
    );
    await tester.pumpAndSettle();
    expect(find.text('福利详情'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('离线样刊'), findsOneWidget);
  });

  testWidgets('a notification tap routes to the event reader', (tester) async {
    final (model, backend, extensions, sources) = await appFixture();
    await tester.pumpWidget(
      TideApp(model: model, extensions: extensions, sources: sources),
    );
    await tester.pumpAndSettle();
    backend.open(const NotificationTarget(sampleSpace, 'signal'));
    await tester.pumpAndSettle();
    expect(find.text('前情与进展'), findsOneWidget);
  });

  testWidgets('startup and resume refresh the persisted official edition', (
    tester,
  ) async {
    final origin = Uri.parse('https://api.tidetrace.example');
    final store = LocalStore.memory();
    await store.commitEdition(
      Edition.parse(
        sample(),
        space: officialSpace,
        origin: origin,
        requireDetails: true,
      ),
    );
    final transport = EditionTransport(advancedEdition(sample(), 'signal'));
    final backend = FakeReminderBackend();
    final model = ReaderModel(
      store,
      transport,
      ReaderConfig(api: origin),
      reminderBackend: backend,
    );
    addTearDown(model.dispose);
    await model.initialize(timers: false);
    final extensions = await ExtensionController.load(store, transport, null);
    final sources = await SourceController.load(store, transport);
    await tester.pumpWidget(
      TideApp(model: model, extensions: extensions, sources: sources),
    );
    await tester.pumpAndSettle();
    expect(model.issue?.sequence, 43);
    expect(
      model.issue?.stories.firstWhere((story) => story.id == 'signal').revision,
      4,
    );

    transport.data = advancedEdition(transport.data, 'signal');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(model.issue?.sequence, 44);
    expect(
      model.issue?.stories.firstWhere((story) => story.id == 'signal').revision,
      5,
    );
  });
}
