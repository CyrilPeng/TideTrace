import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:tidetrace/core/store.dart';
import 'package:tidetrace/core/values.dart';
import 'package:tidetrace/core/edition.dart';

import 'edition_test.dart' show sample, parseSample;

void main() {
  test('a newer edition can restore a previous approved revision', () async {
    final store = LocalStore.memory();
    addTearDown(store.close);
    Edition issue(int sequence, int revision) {
      final data = sample();
      final manifest = data.record('manifest');
      manifest['sequence'] = sequence;
      for (final name in ['home', 'withdrawals']) {
        manifest[name] = '/v1/releases/$sequence/$name.json';
        data.record(name)['sequence'] = sequence;
      }
      final card = data
          .record('home')
          .objects('items')
          .firstWhere((item) => item['id'] == 'paper');
      card['revision'] = revision;
      data.record('details').record('paper')['revision'] = revision;
      if (revision == 3) card['title'] = '新版领取专页';
      if (sequence == 44) {
        card.record('deal').addAll({'status': 'paused', 'claim_url': null});
      }
      return parseSample(data);
    }

    final newer = issue(43, 3);
    final delayed = newer.stories.firstWhere((story) => story.id == 'paper');
    await store.commitEdition(newer);
    await expectLater(store.commitEdition(issue(43, 2)), throwsFormatException);
    await store.commitEdition(issue(44, 2));
    expect(await store.cacheDetail(delayed), isFalse);
    final previous = issue(
      42,
      2,
    ).stories.firstWhere((story) => story.id == 'paper');
    expect(await store.cacheDetail(previous), isTrue);
    final current = Story.restore((await store.get('articles', delayed.key))!);
    expect(current.revision, 2);
    expect(current.deal.data['status'], 'paused');
    expect(await store.find('新版领取专页'), isEmpty);
    await expectLater(store.commitEdition(newer), throwsA(isA<UserProblem>()));
  });

  test('a transaction either saves everything or nothing', () async {
    final store = LocalStore.memory();
    addTearDown(store.close);
    final edition = parseSample(sample());
    await store.commitEdition(edition);
    await expectLater(
      store.apply([
        Mutation('saved', 'abc', {'name': 'abc'}),
        Mutation('articles', 'abc', {'bad': false}),
      ]),
      throwsFormatException,
    );
    expect(await store.get('saved', 'abc'), isNull);
    expect(await store.find('浮标 传感器'), ['sample:harbor']);
    expect(await store.find('浮标', space: 'official'), isEmpty);
    expect(await store.find('%'), isEmpty);
  });
  test(
    'withdrawals persist across retries, archives and late responses',
    () async {
      final store = LocalStore.memory();
      addTearDown(store.close);
      final issue = parseSample(sample());
      await store.commitEdition(issue);
      final story = issue.stories.first;
      await store.put('offline', story.key, story.toJson());
      await store.put('archive/sample', '39', issue.data);
      await store.withdraw('sample', [
        {'id': story.id, 'revision': 4, 'reason': '已撤回'},
      ]);
      expect(await store.get('offline', story.key), isNull);
      expect(await store.cacheDetail(story), isFalse);
      expect(
        await store.find('调整', space: 'sample'),
        isNot(contains(story.key)),
      );
      expect(
        (await store.get('archive/sample', '39'))!.record('details'),
        isNot(contains(story.id)),
      );
      expect(await store.removals('official'), isEmpty);
      await expectLater(
        store.commitEdition(issue),
        throwsA(isA<UserProblem>()),
      );
    },
  );
  test(
    'disk database reopens and migrates without losing Chinese content',
    () async {
      final file = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}tide-${freshId()}.sqlite',
      );
      addTearDown(() async {
        if (await file.exists()) await file.delete();
      });
      final sql = sqlite.sqlite3.open(file.path);
      sql.execute(
        'CREATE TABLE records(bucket TEXT, id TEXT, body TEXT, PRIMARY KEY(bucket,id))',
      );
      sql.execute('PRAGMA user_version=1');
      sql.execute('INSERT INTO records VALUES(?,?,?)', [
        'settings',
        'reader',
        '{"tone":"夜读"}',
      ]);
      sql.close();
      final store = LocalStore(NativeDatabase(file));
      await store.commitEdition(parseSample(sample()));
      await store.close();
      final restored = LocalStore(NativeDatabase(file));
      addTearDown(restored.close);
      expect((await restored.get('settings', 'reader'))?.str('tone'), '夜读');
      expect(
        (await restored.get(
          'editions',
          sampleSpace,
        ))?.record('manifest').integer('sequence'),
        42,
      );
      expect(await restored.find('给阅读留一点空白'), ['sample:letter']);
      expect(await restored.find('空白'), ['sample:letter', 'sample:harbor']);
    },
  );
}
