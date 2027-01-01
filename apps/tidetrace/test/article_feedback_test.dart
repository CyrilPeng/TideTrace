import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/config.dart';
import 'package:tidetrace/core/edition.dart';
import 'package:tidetrace/core/network.dart';
import 'package:tidetrace/core/reader.dart';
import 'package:tidetrace/core/store.dart';
import 'package:tidetrace/core/values.dart';
import 'package:tidetrace/design/design.dart';
import 'package:tidetrace/reading/article.dart';

import 'edition_test.dart' show sample;

class FeedbackTransport implements Transport {
  final requests = <({Uri address, String method, Object? body})>[];

  @override
  Future<Download> fetch(
    Uri address, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Object? body,
    int limit = 4 * 1024 * 1024,
    CancelToken? cancel,
  }) async {
    requests.add((address: address, method: method, body: body));
    return Download(200, utf8.encode('{}'));
  }

  @override
  void dispose() {}
}

void main() {
  testWidgets('official deals can submit feedback to the official endpoint', (
    tester,
  ) async {
    final model = await fixture();
    final transport = model.transport as FeedbackTransport;
    await pumpDeal(tester, model, dealStory(officialSpace));
    final button = find.widgetWithText(TextButton, '报告条件变化或失效');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('提交资源线索'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '官方公开依据');
    await tester.tap(find.text('提交'));
    await tester.pumpAndSettle();

    expect(transport.requests, hasLength(1));
    final request = transport.requests.single;
    expect(request.address.toString(), 'https://feedback.example/feedback');
    expect(request.method, 'POST');
    expect(request.body, {
      'item_id': dealStory(officialSpace).id,
      'type': 'change',
      'text': '官方公开依据',
    });
  });

  for (final space in [sampleSpace, 'self-test', 'source-test']) {
    testWidgets('$space deals never send official feedback', (tester) async {
      final model = await fixture();
      final transport = model.transport as FeedbackTransport;
      await pumpDeal(tester, model, dealStory(space));
      final button = find.widgetWithText(TextButton, '报告条件变化或失效');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('提交资源线索'), findsNothing);
      expect(
        find.text(
          space == sampleSpace
              ? '样刊反馈不会发送。正式服务接入后可提交真实线索。'
              : '自建与第三方内容不会发送到官方反馈服务。',
        ),
        findsOneWidget,
      );
      expect(transport.requests, isEmpty);
    });
  }
}

Future<ReaderModel> fixture() async {
  final transport = FeedbackTransport();
  final model = ReaderModel(
    LocalStore.memory(),
    transport,
    ReaderConfig(
      api: Uri.parse('https://api.example'),
      feedback: Uri.parse('https://feedback.example'),
    ),
  );
  addTearDown(model.dispose);
  await model.initialize(timers: false);
  return model;
}

Story dealStory(String space) {
  final card = sample()
      .record('home')
      .objects('items')
      .firstWhere((item) => item['kind'] == 'deal');
  return Story(space, card);
}

Future<void> pumpDeal(
  WidgetTester tester,
  ReaderModel model,
  Story story,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [readerProvider.overrideWith((ref) => model)],
      child: MaterialApp(
        theme: themeFor(TideStyle.ocean, Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(child: DealPanel(story: story)),
        ),
      ),
    ),
  );
  await tester.pump();
}
