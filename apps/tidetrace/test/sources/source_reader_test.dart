import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/network.dart';
import 'package:tidetrace/sources/source_sdk.dart';

void main() {
  group('dual runtime reading', () {
    test(
      'JSON and script produce the same two pages and three details',
      () async {
        final cards = <List<Json>>[];
        for (final runtime in ['json', 'script']) {
          final definition = SourceFixtures.definition(runtime);
          final reader = SourceReader(SourceFixtures.transport());
          final first = await reader.debugList(
            definition,
            grantedDomains: definition.manifest.domains,
          );
          expect(first.stories, hasLength(2));
          expect(first.nextCursor, '2');
          final second = await reader.debugList(
            definition,
            page: 2,
            cursor: first.nextCursor,
            grantedDomains: definition.manifest.domains,
          );
          expect(second.nextCursor, isNull);
          final stories = [...first.stories, ...second.stories];
          expect(stories.map((story) => story.id), [
            'tide-1',
            'tide-2',
            'tide-3',
          ]);
          expect(stories.map((story) => story.title), ['潮汐档案', '海风来信', '灯塔记录']);
          for (final story in stories) {
            expect(story.space, startsWith('source-'));
            expect(
              story.toStory().space,
              isNot(anyOf('official', 'sample', 'feed')),
            );
            expect(story.toStory().isOfficial, isFalse);
            expect(story.toStory().isPrivate, isTrue);
          }
          final detail = await reader.debugDetail(
            definition,
            stories.first,
            grantedDomains: definition.manifest.domains,
          );
          expect(detail.toStory().blocks.single['text'], contains('合成正文'));
          cards.add(stories.map((story) => story.card).toList());
        }
        expect(cards[0], cards[1]);
      },
    );

    for (final runtime in ['json', 'script']) {
      test(
        '$runtime rejects conflicting detail identities and revisions',
        () async {
          final files = SourceFixtures.files();
          final reader = SourceReader(SourceFixtureTransport(files));
          final definition = SourceFixtures.definition(runtime);
          final grants = definition.manifest.domains;
          final page = await reader.debugList(
            definition,
            grantedDomains: grants,
          );
          final story = page.stories.first;
          final address =
              '${SourceFixtures.contentOrigin}/$runtime/detail-tide-1.json';
          Future<SourceStory> read(Json data) {
            files[address] = utf8.encode(jsonEncode(data));
            return reader.debugDetail(
              definition,
              story,
              grantedDomains: grants,
            );
          }

          for (final conflict in [
            SourceFixtures.detail('tide-2'),
            SourceFixtures.detail(story.id)..['revision'] = 2,
            SourceFixtures.detail(story.id)..['id'] = null,
            SourceFixtures.detail(story.id)..['revision'] = '1',
            SourceFixtures.detail(story.id)..remove('id'),
            SourceFixtures.detail(story.id)..remove('revision'),
          ]) {
            await expectLater(read(conflict), throwsA(isA<SourceProblem>()));
          }
          final valid = await read(SourceFixtures.detail(story.id));
          expect(valid.detail['id'], story.id);
          expect(valid.detail['revision'], 1);
        },
      );
    }

    test('validates page and cursor before sending a request', () async {
      final transport = SourceFixtureTransport(SourceFixtures.files());
      final reader = SourceReader(transport);
      final definition = SourceFixtures.definition('json');
      Future<SourcePage> fetch(int page, String? cursor) => reader.debugList(
        definition,
        page: page,
        cursor: cursor,
        grantedDomains: definition.manifest.domains,
      );
      await expectLater(fetch(0, null), throwsA(_code('FORMAT')));
      await expectLater(fetch(1, '2'), throwsA(_code('FORMAT')));
      await expectLater(fetch(2, ''), throwsA(_code('FORMAT')));
      await expectLater(fetch(2, ' '), throwsA(_code('FORMAT')));
      await expectLater(fetch(2, 'x' * 1025), throwsA(_code('LIMIT')));
      final singlePage = SourceFixtures.definitionJson('json')
        ..['capabilities'] = ['list', 'detail'];
      await expectLater(
        reader.debugList(
          SourceDefinition.fromJson(singlePage),
          cursor: 'next',
          grantedDomains: definition.manifest.domains,
        ),
        throwsA(_code('CAPABILITY')),
      );
      expect(transport.requests, isEmpty);
    });

    test('forwards an opaque cursor independently of the page number', () async {
      const cursor = 'part/2?name=甲&more=1';
      final data = SourceFixtures.definitionJson('json');
      data['list']['path'] = '/page/{page}?after={cursor}';
      final definition = SourceDefinition.fromJson(data);
      final address =
          '${SourceFixtures.contentOrigin}/page/2?after=${Uri.encodeComponent(cursor)}';
      final transport = SourceFixtureTransport({
        address: utf8.encode(jsonEncode(SourceFixtures.page(2))),
      });
      final result = await SourceReader(transport).debugList(
        definition,
        page: 2,
        cursor: cursor,
        grantedDomains: definition.manifest.domains,
      );
      expect(result.stories.single.id, 'tide-3');
      expect(transport.requests.single.queryParameters, {'after': cursor});
    });

    test(
      'host spaces ignore malicious content identities and isolate sources',
      () async {
        final transport = SourceFixtures.transport();
        final client = SourceRepositoryClient(transport);
        final host = SourceHost(hostVersion: '1.0.0');
        await host.addRepository(
          Uri.parse(SourceFixtures.repositoryUri),
          client,
        );
        final stories = <SourceStory>[];
        for (final id in ['synthetic-json', 'synthetic-script']) {
          final plan = await host.prepareInstall(
            'synthetic-lab',
            id,
            '1.0.0',
            client,
          );
          final installed = host.confirmInstall(
            plan,
            confirmed: true,
            grantedDomains: {SourceFixtures.contentOrigin},
          );
          final page = await SourceReader(transport).list(installed);
          expect(page.stories.first.card['space'], isNull);
          expect(page.stories.first.toStory().space, installed.space);
          stories.add(page.stories.first);
        }
        expect(stories[0].id, stories[1].id);
        expect(stories[0].space, isNot(stories[1].space));
        expect(stories[0].key, isNot(stories[1].key));
      },
    );
  });

  group('authorization and resource limits', () {
    test('denies an ungranted domain before Transport is called', () async {
      final transport = SourceFixtureTransport(SourceFixtures.files());
      final definition = SourceFixtures.definition('json');
      await expectLater(
        SourceReader(transport).debugList(definition),
        throwsA(_code('DOMAIN')),
      );
      expect(transport.requests, isEmpty);
    });

    test('checks each declared origin independently', () async {
      final data = SourceFixtures.definitionJson(
        'json',
        domains: [SourceFixtures.contentOrigin, 'https://evil.example'],
      );
      (data['list']! as Json)['origin'] = 'https://evil.example';
      final definition = SourceDefinition.fromJson(data);
      final files = SourceFixtures.files();
      files['https://evil.example/json/page-1.json'] =
          files['${SourceFixtures.contentOrigin}/json/page-1.json']!;
      final transport = SourceFixtureTransport(files);
      final reader = SourceReader(transport);
      await expectLater(
        reader.debugList(
          definition,
          grantedDomains: {SourceFixtures.contentOrigin},
        ),
        throwsA(_code('DOMAIN')),
      );
      expect(transport.requests, isEmpty);
      final page = await reader.debugList(
        definition,
        grantedDomains: {'https://evil.example'},
      );
      expect(page.stories, hasLength(2));
      expect(transport.requests.single.host, 'evil.example');
    });

    test('enforces response bytes, item count and JSON depth', () async {
      final definition = SourceFixtures.definition('json');
      for (final limits in [
        const SourceLimits(maxResponseBytes: 16),
        const SourceLimits(maxItemsPerPage: 1),
        const SourceLimits(maxJsonDepth: 2),
      ]) {
        await expectLater(
          SourceReader(
            SourceFixtures.transport(),
            limits: limits,
          ).debugList(definition, grantedDomains: definition.manifest.domains),
          throwsA(_code('LIMIT')),
        );
      }
    });

    test(
      'enforces repository and definition size even if Transport ignores its hint',
      () async {
        final client = SourceRepositoryClient(
          SourceFixtures.transport(),
          limits: const SourceLimits(maxRepositoryBytes: 16),
        );
        await expectLater(
          client.fetch(Uri.parse(SourceFixtures.repositoryUri)),
          throwsA(_code('LIMIT')),
        );
        final definitionClient = SourceRepositoryClient(
          SourceFixtures.transport(),
          limits: const SourceLimits(maxDefinitionBytes: 16),
        );
        await expectLater(
          definitionClient.definition(
            SourceFixtures.repository(),
            'synthetic-json',
            '1.0.0',
          ),
          throwsA(_code('LIMIT')),
        );
      },
    );

    test('maps script step and memory budgets to limit failures', () async {
      for (final limits in [
        const SourceLimits(maxScriptSteps: 1),
        const SourceLimits(maxScriptMemoryBytes: 128),
      ]) {
        final definition = SourceFixtures.definition('script');
        await expectLater(
          SourceReader(
            SourceFixtures.transport(),
            limits: limits,
          ).debugList(definition, grantedDomains: definition.manifest.domains),
          throwsA(_code('LIMIT')),
        );
      }
    });
  });

  group('timeout, cancellation and isolation', () {
    test(
      'times out a waiting Transport and leaves other sources usable',
      () async {
        final transport = _RoutingTransport();
        final definition = SourceFixtures.definition('json');
        final reader = SourceReader(
          transport,
          limits: const SourceLimits(
            requestTimeout: Duration(milliseconds: 20),
          ),
        );
        await expectLater(
          reader.debugList(
            definition,
            grantedDomains: definition.manifest.domains,
          ),
          throwsA(_code('TIMEOUT')),
        );
        final script = SourceFixtures.definition('script');
        final other = await SourceReader(
          SourceFixtures.transport(),
        ).debugList(script, grantedDomains: script.manifest.domains);
        expect(other.stories, hasLength(2));
      },
    );

    test('cancels one task without poisoning later reads', () async {
      final transport = _RoutingTransport();
      final definition = SourceFixtures.definition('json');
      final reader = SourceReader(transport);
      final cancellation = SourceCancellation();
      final pending = reader.debugList(
        definition,
        grantedDomains: definition.manifest.domains,
        cancel: cancellation,
      );
      await transport.started.future;
      final expectation = expectLater(pending, throwsA(_code('CANCELLED')));
      cancellation.cancel();
      await expectation;
      expect(cancellation.isCancelled, isTrue);

      final script = SourceFixtures.definition('script');
      final result = await SourceReader(
        SourceFixtures.transport(),
      ).debugList(script, grantedDomains: script.manifest.domains);
      expect(result.stories.first.id, 'tide-1');
    });

    test('terminates a script exceeding its deadline', () async {
      final definition = SourceFixtures.definition('script');
      await expectLater(
        SourceReader(
          SourceFixtures.transport(),
          limits: const SourceLimits(scriptTimeout: Duration(milliseconds: 1)),
        ).debugList(definition, grantedDomains: definition.manifest.domains),
        throwsA(_code('TIMEOUT')),
      );
    });

    test('disabled or incompatible sources cannot read', () async {
      final transport = SourceFixtures.transport();
      final client = SourceRepositoryClient(transport);
      final host = SourceHost(hostVersion: '1.0.0');
      await host.addRepository(Uri.parse(SourceFixtures.repositoryUri), client);
      final plan = await host.prepareInstall(
        'synthetic-lab',
        'synthetic-json',
        '1.0.0',
        client,
      );
      host.confirmInstall(
        plan,
        confirmed: true,
        grantedDomains: {SourceFixtures.contentOrigin},
      );
      host.disable('synthetic-lab', 'synthetic-json');
      expect(
        () => SourceReader(transport).list(host.installed.single),
        throwsA(_code('DISABLED')),
      );
      expect(
        () => SourceReader(SourceFixtures.transport(), hostVersion: '0.9.0')
            .debugList(
              SourceFixtures.definition('json'),
              grantedDomains: {SourceFixtures.contentOrigin},
            ),
        throwsA(_code('COMPATIBILITY')),
      );
    });
  });
}

typedef Json = Map<String, dynamic>;

Matcher _code(String code) =>
    isA<SourceProblem>().having((error) => error.code, 'code', code);

final class _RoutingTransport implements Transport {
  final started = Completer<void>.sync();
  final _files = SourceFixtures.files();

  @override
  Future<Download> fetch(
    Uri address, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Object? body,
    int limit = 4 * 1024 * 1024,
    CancelToken? cancel,
  }) {
    if (address.toString() ==
        '${SourceFixtures.contentOrigin}/json/page-1.json') {
      if (!started.isCompleted) started.complete();
      return Completer<Download>().future;
    }
    final bytes = _files[address.toString()];
    return Future.value(
      Download(
        bytes == null ? 404 : 200,
        bytes == null ? Uint8List(0) : Uint8List.fromList(bytes),
      ),
    );
  }

  @override
  void dispose() {}
}
