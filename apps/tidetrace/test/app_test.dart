import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/app.dart';
import 'package:tidetrace/core/config.dart';
import 'package:tidetrace/core/network.dart';
import 'package:tidetrace/core/reader.dart';
import 'package:tidetrace/core/store.dart';
import 'package:tidetrace/extensions/extension_controller.dart';
import 'package:tidetrace/sources/source_controller.dart';

import 'edition_test.dart' show sample;

class NoNetwork implements Transport {
  final requests = <Uri>[];

  @override
  Future<Download> fetch(
    Uri address, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Object? body,
    int limit = 4 * 1024 * 1024,
    CancelToken? cancel,
  }) async {
    requests.add(address);
    throw StateError('测试不应访问网络');
  }

  @override
  void dispose() {}
}

Future<(ReaderModel, ExtensionController, SourceController, NoNetwork)>
fixture() async {
  final store = LocalStore.memory();
  final transport = NoNetwork();
  final model = ReaderModel(store, transport, const ReaderConfig());
  await model.initialize(sample: jsonEncode(sample()), timers: false);
  final extensions = await ExtensionController.load(store, transport, null);
  final sources = await SourceController.load(store, transport);
  model.sourceDetail = sources.detail;
  return (model, extensions, sources, transport);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('one cold-start app link creates one reader route', (
    tester,
  ) async {
    final (model, extensions, sources, _) = await fixture();
    addTearDown(model.dispose);
    const address = 'tidetrace://event/signal';
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.llfbandit.app_links/messages'),
      (call) async => call.method == 'getInitialLink' ? address : null,
    );
    messenger.setMockStreamHandler(
      const EventChannel('com.llfbandit.app_links/events'),
      MockStreamHandler.inline(
        onListen: (_, events) => events.success(address),
      ),
    );
    await tester.pumpWidget(
      TideApp(model: model, extensions: extensions, sources: sources),
    );
    await tester.pumpAndSettle();
    expect(find.text('事件阅读'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('离线样刊'), findsOneWidget);
  });

  testWidgets(
    'mobile reads an event and desktop keeps list and reader together',
    (tester) async {
      final (model, extensions, sources, transport) = await fixture();
      addTearDown(model.dispose);
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        TideApp(model: model, extensions: extensions, sources: sources),
      );
      await tester.pumpAndSettle();
      expect(find.text('免费 AI 额度调整，老用户需要做什么？'), findsOneWidget);
      expect(find.text('离线样刊'), findsOneWidget);
      await tester.tap(find.text('免费 AI 额度调整，老用户需要做什么？'));
      await tester.pumpAndSettle();
      expect(find.text('前情与进展'), findsOneWidget);
      expect(find.text('本次更正'), findsOneWidget);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(1280, 900);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('免费 AI 额度调整，老用户需要做什么？').first);
      await tester.pumpAndSettle();
      expect(find.text('事件阅读'), findsOneWidget);
      expect(find.text('精选'), findsOneWidget);
      expect(tester.takeException(), isNull);

      for (final style in ['orchard', 'quiet', 'journal', 'desk', 'ocean']) {
        await model.configure({'style': style, 'compact': style == 'desk'});
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
      expect(transport.requests, isEmpty);
    },
  );

  testWidgets(
    'private startup with official refresh disabled never calls official',
    (tester) async {
      final store = LocalStore.memory();
      final transport = NoNetwork();
      addTearDown(store.close);
      await store.put('settings', 'reader', {
        'start': 'subscriptions',
        'refresh': false,
      });
      final model = ReaderModel(
        store,
        transport,
        ReaderConfig(api: Uri.parse('https://api.tidetrace.example')),
      );
      await model.initialize(timers: false);
      final extensions = await ExtensionController.load(store, transport, null);
      final sources = await SourceController.load(store, transport);
      addTearDown(model.dispose);
      await tester.pumpWidget(
        TideApp(model: model, extensions: extensions, sources: sources),
      );
      await tester.pumpAndSettle();
      expect(find.text('我的订阅'), findsOneWidget);
      expect(find.text('从这里开始自己的阅读'), findsOneWidget);
      expect(transport.requests, isEmpty);
    },
  );
}
