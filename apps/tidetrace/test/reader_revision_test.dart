import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/app.dart';
import 'package:tidetrace/core/config.dart';
import 'package:tidetrace/core/edition.dart';
import 'package:tidetrace/core/network.dart';
import 'package:tidetrace/core/reader.dart';
import 'package:tidetrace/core/store.dart';
import 'package:tidetrace/core/values.dart';
import 'package:tidetrace/design/widgets.dart' show Label;
import 'package:tidetrace/extensions/extension_controller.dart';
import 'package:tidetrace/sources/source_controller.dart';

import 'edition_test.dart' show origin;
import 'notifications_test.dart' show FakeReminderBackend, advancedEdition;
import 'reading_service_test.dart' show Playback;

class _DelayedPlayback extends Playback {
  final requested = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<Download> fetch(
    Uri address, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Object? body,
    int limit = 4 * 1024 * 1024,
    CancelToken? cancel,
  }) async {
    final reply = await super.fetch(address, headers: headers);
    if (address.path.startsWith('/v1/items/')) {
      requested.complete();
      await resume.future;
    }
    return reply;
  }
}

Json _card(Json data, String id) =>
    data.record('home').objects('items').firstWhere((item) => item['id'] == id);

Edition _edition(Json data) => Edition.parse(
  data,
  space: officialSpace,
  origin: origin,
  requireDetails: true,
);

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Finder _status(String title) => find.byWidgetPredicate(
  (widget) => widget is Label && widget.title == title,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ReaderModel model;
  late Playback http;

  Future<void> initialize({bool withLinks = false, Playback? transport}) async {
    http = transport ?? Playback();
    final data = http.data;
    final paper = _card(data, 'paper');
    paper['allow_offline'] = true;
    paper.record('deal')['claim_url'] = 'https://paper.invalid/first';
    if (withLinks) {
      const equivalent = 'https://PAPER.Invalid:443/first#apply';
      const evidence = 'https://paper.invalid/terms';
      final detail = data.record('details').record('paper');
      final reference = detail.objects('references').single;
      detail['references'] = [
        {...reference, 'title': '领取说明', 'url': equivalent},
        {...reference, 'title': '独立出处', 'url': evidence},
      ];
      detail['blocks'] = [
        {'type': 'link', 'text': '正文领取', 'url': equivalent},
        {'type': 'image', 'text': '领取配图', 'url': equivalent},
        {'type': 'link', 'text': '正文依据', 'url': evidence},
        {'type': 'image', 'text': '条款配图', 'url': evidence},
      ];
      data.record('details').record('harbor')['blocks'] = detail['blocks'];
    }
    data.record('home')
      ..['demo'] = false
      ..['placements'] = []
      ..['messages'] = []
      ..['items'] = [paper, _card(data, 'harbor'), _card(data, 'letter')];
    final store = LocalStore.memory();
    await store.commitEdition(_edition(data));
    model = ReaderModel(
      store,
      http,
      ReaderConfig(api: origin),
      clock: () => DateTime.utc(2027, 1, 2, 12),
      reminderBackend: FakeReminderBackend(),
    );
    addTearDown(model.dispose);
    await model.initialize(timers: false);
    await model.configure({'refresh': false});
  }

  Story story(String id) =>
      model.issue!.stories.firstWhere((entry) => entry.id == id);

  Json advance(String id) {
    final next = advancedEdition(http.data, id);
    final card = _card(next, id);
    next.record('details').record(id)['revision'] = card['revision'];
    http.data
      ..clear()
      ..addAll(next);
    return card;
  }

  Future<void> expireOffer() async {
    advance('paper').record('deal')
      ..['status'] = 'expired'
      ..['claim_url'] = null;
    await model.refresh();
    expect(model.failure(officialSpace), isNull);
  }

  void pauseWithoutRevision() {
    advance('harbor');
    _card(http.data, 'paper').record('deal')
      ..['status'] = 'paused'
      ..['claim_url'] = null;
  }

  List<String> recordLaunches(WidgetTester tester) {
    final launches = <String>[];
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      launches.add(call.arguments['url'] as String);
      return true;
    });
    return launches;
  }

  void checkLink(String label, {required bool enabled}) {
    expect(find.text(label), findsOneWidget);
    final action = find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate(
        (widget) => widget is ListTile && widget.onTap != null,
      ),
    );
    expect(action, enabled ? findsOneWidget : findsNothing);
  }

  Future<void> start(WidgetTester tester, {double width = 480}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 900);
    addTearDown(tester.view.reset);
    final extensions = await ExtensionController.load(model.store, http, null);
    final sources = await SourceController.load(model.store, http);
    await tester.pumpWidget(
      TideApp(model: model, extensions: extensions, sources: sources),
    );
    await tester.pumpAndSettle();
  }

  for (final width in [480.0, 1440.0]) {
    testWidgets('open offer tracks early expiry at width $width', (
      tester,
    ) async {
      await initialize();
      await start(tester, width: width);
      await _tap(tester, story('paper').title);
      expect(find.text('核对条件并前往'), findsOneWidget);
      await expireOffer();
      await tester.pumpAndSettle();
      expect(_status('已失效'), findsOneWidget);
      expect(find.text('当前不可领取'), findsOneWidget);
      expect(find.text('核对条件并前往'), findsNothing);
    });
  }

  testWidgets('same-revision pause and recovery guard every deal link', (
    tester,
  ) async {
    await initialize(withLinks: true);
    final original = story('paper');
    final launches = recordLaunches(tester);
    await start(tester, width: 1440);
    await _tap(tester, original.title);
    checkLink('正文领取', enabled: false);
    checkLink('领取说明', enabled: false);
    checkLink('正文依据', enabled: true);
    checkLink('独立出处', enabled: true);
    expect(find.text('按隐私设置打开图片'), findsOneWidget);
    await _tap(tester, '独立出处');
    pauseWithoutRevision();
    await model.refresh();
    await tester.pumpAndSettle();
    await _tap(tester, '继续访问');
    expect(launches, isEmpty);
    expect(story('paper').revision, original.revision);
    expect(
      (await model.detail(original)).deal.destination(model.now()),
      isNull,
    );
    expect(_status('暂停收录'), findsOneWidget);
    expect(find.text('核对条件并前往'), findsNothing);
    for (final label in ['正文领取', '领取说明', '正文依据', '独立出处']) {
      checkLink(label, enabled: false);
    }
    expect(find.text('按隐私设置打开图片'), findsNothing);
    expect(find.text('条款配图'), findsOneWidget);
    advance('harbor');
    _card(http.data, 'paper')['deal'] = original.deal.data;
    await model.refresh();
    await tester.pumpAndSettle();
    expect(find.text('核对条件并前往'), findsOneWidget);
    checkLink('领取说明', enabled: false);
    checkLink('独立出处', enabled: true);
  });

  testWidgets('ordinary articles retain their link and image controls', (
    tester,
  ) async {
    await initialize(withLinks: true);
    await start(tester);
    await _tap(tester, story('harbor').title);
    checkLink('正文领取', enabled: true);
    expect(find.text('按隐私设置打开图片'), findsNWidgets(2));
  });

  test(
    'a delayed detail inherits the current card on the same revision',
    () async {
      final transport = _DelayedPlayback();
      await initialize(transport: transport);
      final paper = story('paper').metadata;
      await model.store.put('articles', paper.key, paper.toJson());
      final pending = model.detail(paper);
      await transport.requested.future;
      pauseWithoutRevision();
      await model.refresh();
      transport.resume.complete();
      final result = await pending;
      expect(result.deal.destination(model.now()), isNull);
      expect(result.deal.status(model.now()), '暂停收录');
      expect(result.hasDetail, isTrue);
      expect((await model.lookup(paper.key))?.card, result.card);
    },
  );

  testWidgets('a later edition can reinstate a lower offer revision', (
    tester,
  ) async {
    await initialize();
    final previous = story('paper');
    await start(tester);
    await _tap(tester, previous.title);
    advance('paper')
      ..['revision'] = 1
      ..['title'] = '重新发布的纸鸢笔记';
    _card(http.data, 'paper').record('deal')
      ..['status'] = 'paused'
      ..['claim_url'] = null;
    http.data.record('details').record('paper')['revision'] = 1;
    await model.refresh();
    await tester.pumpAndSettle();
    expect(model.failure(officialSpace), isNull);
    expect(find.text('重新发布的纸鸢笔记'), findsOneWidget);
    expect(_status('暂停收录'), findsOneWidget);
    expect(find.text('核对条件并前往'), findsNothing);
    expect((await model.detail(previous)).revision, 1);
  });

  testWidgets('confirmation checks the persisted revision and withdrawal', (
    tester,
  ) async {
    await initialize();
    final launches = recordLaunches(tester);
    await start(tester);
    await _tap(tester, story('paper').title);
    await _tap(tester, '核对条件并前往');
    const replacement = 'https://paper.invalid/second';
    advance('harbor');
    _card(http.data, 'paper').record('deal')['claim_url'] = replacement;
    await model.store.commitEdition(_edition(http.data));
    await _tap(tester, '继续访问');
    expect(launches, isEmpty);

    await model.reload();
    await tester.pumpAndSettle();
    await _tap(tester, '核对条件并前往');
    await _tap(tester, '继续访问');
    expect(launches, [replacement]);

    await _tap(tester, '核对条件并前往');
    await model.store.withdraw(officialSpace, [
      {'id': 'paper', 'revision': 4, 'reason': '已撤回'},
    ]);
    await _tap(tester, '继续访问');
    expect(launches, [replacement]);
  });

  testWidgets('offline opens the saved revision until withdrawal', (
    tester,
  ) async {
    await initialize();
    final saved = story('harbor');
    await model.toggle('offline', saved);
    advance('harbor');
    await model.refresh();
    await model.reload();
    http.paths.clear();
    http.detailsStatus = 404;
    await start(tester);
    await _tap(tester, '我的');
    await _tap(tester, '离线阅读');
    await _tap(tester, saved.title);
    expect(http.paths, isEmpty);
    expect(find.textContaining('离线旧版'), findsOneWidget);
    expect(find.text(saved.blocks.first.str('text')), findsOneWidget);
    expect(model.read(story('harbor')), isFalse);
    expect((await model.lookup(saved.key))?.revision, 2);

    await model.store.withdraw(officialSpace, [
      {'id': saved.id, 'revision': 3, 'reason': '授权调整'},
    ]);
    await model.reload();
    await tester.pumpAndSettle();
    expect(find.text('授权调整'), findsOneWidget);
    expect(find.text(saved.blocks.first.str('text')), findsNothing);
    expect(find.byTooltip('分享'), findsNothing);
    expect(await model.lookup(saved.key, offline: true), isNull);
  });

  testWidgets('an offline deal cannot restore obsolete terms or actions', (
    tester,
  ) async {
    await initialize();
    final saved = story('paper');
    await model.toggle('offline', saved);
    await expireOffer();
    final expired = story('paper');
    advance('harbor');
    http.data.record('home')['items'] = [
      _card(http.data, 'harbor'),
      _card(http.data, 'letter'),
    ];
    await model.refresh();
    expect(model.issue!.stories.any((item) => item.id == 'paper'), isFalse);
    http.paths.clear();
    await start(tester);
    await _tap(tester, '我的');
    await _tap(tester, '离线阅读');
    expect(find.textContaining('已失效'), findsOneWidget);
    await _tap(tester, saved.title);
    expect(http.paths, isEmpty);
    expect(find.textContaining('离线旧版'), findsOneWidget);
    expect(_status('已失效'), findsOneWidget);
    expect(find.text('核对条件并前往'), findsNothing);
    expect(model.read(expired), isFalse);
  });

  testWidgets('withdrawn bookmarks keep their reason and can be removed', (
    tester,
  ) async {
    await initialize();
    final letter = story('letter');
    await model.toggle('saved', letter);
    http.data.record('withdrawals')['entries'] = [
      {'id': letter.id, 'revision': 2, 'reason': '授权调整'},
    ];
    http.data.record('home')['sequence'] = 0;
    await model.refresh();
    expect(model.failure(officialSpace), isNotNull);
    await start(tester);
    await _tap(tester, '我的');
    await _tap(tester, '收藏');
    expect(find.text('授权调整'), findsOneWidget);
    expect(find.text(letter.title), findsNothing);
    expect(find.text('这里还没有内容'), findsNothing);
    await tester.tap(find.byTooltip('取消收藏'));
    await tester.pumpAndSettle();
    expect(find.text('这里还没有内容'), findsOneWidget);
    expect(model.entries('saved'), isEmpty);
    expect(await model.store.get('saved', letter.key), isNull);
    expect(model.gone(letter.key), isTrue);
  });
}
