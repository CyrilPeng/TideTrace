import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/config.dart';
import 'package:tidetrace/core/reader.dart';
import 'package:tidetrace/core/store.dart';
import 'package:tidetrace/design/design.dart';
import 'package:tidetrace/reading/sources.dart';
import 'package:tidetrace/sources/source_controller.dart';
import 'package:tidetrace/sources/source_sdk.dart';

Future<SourceController> _install(
  LocalStore store,
  SourceFixtureTransport transport,
  String runtime,
) async {
  final controller = await SourceController.load(store, transport);
  final repository = await controller.addRepository(
    SourceFixtures.repositoryUri,
  );
  final plan = await controller.prepare(
    repository.id,
    'synthetic-$runtime',
    '1.0.0',
  );
  await controller.install(plan, plan.addedDomains, false);
  return controller;
}

void main() {
  test(
    'removing a disabled repository keeps reading data and identity',
    () async {
      final store = LocalStore.memory();
      addTearDown(store.close);
      final transport = SourceFixtureTransport(SourceFixtures.files());
      final controller = await _install(store, transport, 'json');
      addTearDown(controller.dispose);
      final source = controller.host.installed.single;
      final first = await controller.refresh(source);
      final story = first.stories.first.toStory();
      await store.put('saved', story.key, story.metadata.toJson());
      await controller.enable(source, false);
      await controller.removeRepository(source.repositoryId);
      final restored = await SourceController.load(store, transport);
      addTearDown(restored.dispose);
      expect(restored.host.repositories, isEmpty);
      expect(restored.host.installed, isEmpty);
      expect(await store.get('sourcePages', source.space), isNull);
      expect(await store.get('saved', story.key), isNotNull);
      expect(await store.get('articles', story.key), isNotNull);
      const other = 'https://other.example/index.json';
      transport.files[other] = transport.files[SourceFixtures.repositoryUri]!;
      await expectLater(
        restored.addRepository(other),
        throwsA(isA<SourceProblem>()),
      );
      expect(restored.host.repositories, isEmpty);
      await restored.addRepository(SourceFixtures.repositoryUri);
      expect(restored.host.installed, isEmpty);
      final plan = await restored.prepare(
        source.repositoryId,
        source.definition.id,
        '1.0.0',
      );
      expect(plan.addedDomains, isNotEmpty);
    },
  );

  for (final runtime in ['json', 'script']) {
    test(
      '$runtime leaves the cached story and search index intact on a detail mismatch',
      () async {
        final store = LocalStore.memory();
        addTearDown(store.close);
        final transport = SourceFixtureTransport(SourceFixtures.files());
        final controller = await _install(store, transport, runtime);
        addTearDown(controller.dispose);
        final page = await controller.refresh(controller.host.installed.single);
        final card = page.stories.first.toStory();
        final cached = await controller.detail(card);
        final address =
            '${SourceFixtures.contentOrigin}/$runtime/detail-tide-1.json';
        transport.files[address] = utf8.encode(
          jsonEncode(SourceFixtures.detail('tide-2')),
        );

        await expectLater(
          controller.detail(card),
          throwsA(isA<SourceProblem>()),
        );
        expect(await store.get('articles', card.key), cached.toJson());
        expect(await store.find('tide-1 的合成正文'), [card.key]);
        expect(await store.find('tide-2 的合成正文'), isEmpty);
      },
    );

    test(
      '$runtime resumes the next page, preserves the first on failure and stops at the end',
      () async {
        final store = LocalStore.memory();
        addTearDown(store.close);
        final transport = SourceFixtureTransport(SourceFixtures.files());
        final controller = await _install(store, transport, runtime);
        final first = controller.host.installed.single;
        expect(controller.canLoadNextPage(first), isFalse);
        const cursor = 'opaque:part/two';
        final base = '${SourceFixtures.contentOrigin}/$runtime';
        transport.files['$base/page-1.json'] = utf8.encode(
          jsonEncode(SourceFixtures.page(1)..['next'] = cursor),
        );
        await controller.refresh(first);
        controller.dispose();

        final restored = await SourceController.load(store, transport);
        addTearDown(restored.dispose);
        final source = restored.host.installed.single;
        expect(restored.canLoadNextPage(source), isTrue);
        final previous = await store.get('sourcePages', source.space);
        final entries = await store.list('articles');
        final requests = transport.requests.length;
        await expectLater(
          restored.refresh(source, cursor: 'stale'),
          throwsA(isA<SourceProblem>()),
        );
        expect(transport.requests, hasLength(requests));
        for (final invalid in [cursor, ' ', 2]) {
          transport.files['$base/page-2.json'] = utf8.encode(
            jsonEncode(SourceFixtures.page(2)..['next'] = invalid),
          );
          await expectLater(
            restored.loadNextPage(source),
            throwsA(isA<SourceProblem>()),
          );
          expect(transport.requests.last.toString(), '$base/page-2.json');
          expect(await store.get('sourcePages', source.space), previous);
          expect(await store.list('articles'), entries);
          expect(restored.canLoadNextPage(source), isTrue);
        }

        transport.files['$base/page-2.json'] = utf8.encode(
          jsonEncode(SourceFixtures.page(2)),
        );
        final pending = restored.loadNextPage(source);
        await expectLater(
          restored.loadNextPage(source),
          throwsA(isA<SourceProblem>()),
        );
        final second = await pending;
        expect(second.stories.single.id, 'tide-3');
        expect(restored.canLoadNextPage(source), isFalse);
        final after = transport.requests.length;
        await expectLater(
          restored.loadNextPage(source),
          throwsA(isA<SourceProblem>()),
        );
        expect(transport.requests, hasLength(after));
        await restored.refresh(source);
        expect(restored.canLoadNextPage(source), isTrue);
        await restored.loadNextPage(source);
        expect((await restored.stories(source)).map((story) => story.id), [
          'tide-1',
          'tide-2',
          'tide-3',
        ]);
      },
    );
  }

  test(
    'overlapping pages retain cached details and reject older revisions',
    () async {
      final store = LocalStore.memory();
      addTearDown(store.close);
      final transport = SourceFixtureTransport(SourceFixtures.files());
      final controller = await _install(store, transport, 'json');
      addTearDown(controller.dispose);
      final source = controller.host.installed.single;
      final first = await controller.refresh(source);
      final cached = await controller.detail(first.stories.first.toStory());
      final cards = SourceFixtures.cards();
      final items = [cards.last, cards.first, cards[1]];
      const address = '${SourceFixtures.contentOrigin}/json/page-2.json';
      transport.files[address] = utf8.encode(jsonEncode({'items': items}));
      await controller.loadNextPage(source);
      expect(await controller.stories(source), hasLength(3));
      expect(await store.get('articles', cached.key), cached.toJson());

      await controller.refresh(source);
      final later = first.stories.last.toStory();
      final newer = later.toJson()..['card'] = {...later.card, 'revision': 2};
      await store.put('articles', later.key, newer);
      final progress = await store.get('sourcePages', source.space);
      await expectLater(
        controller.loadNextPage(source),
        throwsA(isA<SourceProblem>()),
      );
      expect(await store.get('articles', later.key), newer);
      expect(await store.get('articles', cached.key), cached.toJson());
      expect(await store.get('sourcePages', source.space), progress);
    },
  );

  test(
    'rejects invalid or unbound saved pagination state before fetching',
    () async {
      final store = LocalStore.memory();
      addTearDown(store.close);
      final transport = SourceFixtureTransport(SourceFixtures.files());
      final controller = await _install(store, transport, 'json');
      final source = controller.host.installed.single;
      await controller.refresh(source);
      final saved = (await store.get('sourcePages', source.space))!;
      controller.dispose();
      final count = transport.requests.length;
      for (final invalid in [
        {...saved, 'page': 0},
        {...saved, 'page': '1'},
        {...saved, 'page': 0x7fffffffffffffff},
        {...saved, 'next': ''},
        {...saved, 'next': 'x' * 1025},
        {...saved, 'digest': 'different-release'},
        {'next': '2'},
      ]) {
        await store.put('sourcePages', source.space, invalid);
        final restored = await SourceController.load(store, transport);
        final current = restored.host.installed.single;
        expect(restored.canLoadNextPage(current), isFalse);
        await expectLater(
          restored.loadNextPage(current),
          throwsA(isA<SourceProblem>()),
        );
        expect(await restored.stories(current), hasLength(2));
        restored.dispose();
      }
      expect(transport.requests, hasLength(count));
    },
  );

  testWidgets('the installed source exposes the next page only on demand', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = LocalStore.memory();
    final transport = SourceFixtureTransport(SourceFixtures.files());
    final controller = await _install(store, transport, 'json');
    final model = ReaderModel(store, transport, const ReaderConfig());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceProvider.overrideWith((ref) => controller),
          readerProvider.overrideWith((ref) => model),
        ],
        child: MaterialApp(
          theme: themeFor(TideStyle.ocean, Brightness.light),
          home: const ExtensionSourcesScreen(),
        ),
      ),
    );
    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('潮汐档案'), findsOneWidget);
    expect(find.text('灯塔记录'), findsNothing);
    await tester.tap(find.text('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('潮汐档案'), findsOneWidget);
    expect(find.text('灯塔记录'), findsOneWidget);
    expect(find.text('下一页'), findsNothing);
    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('下一页'), findsOneWidget);
    expect(find.text('潮汐档案'), findsOneWidget);
    await tester.tap(find.widgetWithText(ExpansionTile, '合成来源实验室'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移除仓库'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(controller.host.installed, hasLength(1));
    await tester.tap(find.text('移除仓库'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认移除'));
    await tester.pumpAndSettle();
    expect(find.text('默认没有第三方源'), findsOneWidget);
    expect(controller.host.repositories, isEmpty);
    expect(controller.host.installed, isEmpty);
  });
}
