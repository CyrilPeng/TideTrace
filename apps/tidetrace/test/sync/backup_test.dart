import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/edition.dart';
import 'package:tidetrace/core/store.dart';
import 'package:tidetrace/core/values.dart';
import 'package:tidetrace/feeds/feed_service.dart';

import 'fixtures.dart';

class FailingStore extends LocalStore {
  FailingStore() : super(LocalStore.memory().executor);

  bool fail = false;

  @override
  Future<void> apply(Iterable<Mutation> updates) {
    if (!fail) return super.apply(updates);
    return transaction(() async {
      await super.apply(updates);
      throw StateError('模拟事务失败');
    });
  }
}

void main() {
  const feeds = {
    'RSS':
        '<rss version="2.0"><channel><title>日报</title><item>'
        '<title>文章</title><link>https://news.example/1</link>'
        '</item></channel></rss>',
    'Atom':
        '<feed xmlns="http://www.w3.org/2005/Atom"><title>日报</title>'
        '<entry><title>文章</title><link href="https://news.example/1"/>'
        '</entry></feed>',
    'JSON Feed':
        '{"version":"https://jsonfeed.org/version/1.1","title":"日报",'
        '"items":[{"id":"1","title":"文章","url":"https://news.example/1"}]}',
  };
  for (final format in feeds.entries) {
    test('S02/S03 无署名的 ${format.key} 收藏可备份、恢复和同步', () async {
      final server = FakeDav();
      final source = Device(server);
      final service = FeedService(source.store, FakeDav()..file = format.value);
      await service.importTargets([await service.probe(address)]);
      await service.refresh((await source.store.get('feeds', feedId))!);
      final article = Story.restore(
        (await source.store.list('articles')).values.single,
      );
      expect(article.author, isEmpty);
      expect(article.card.containsKey('byline'), isFalse);
      final legacy = Story(article.space, {...article.card, 'byline': ''});
      await source.store.apply([
        bookmark(article),
        bookmark(legacy, bucket: 'later'),
      ]);

      final backup = await source.engine.backup();
      expect(backup.count, 3);
      expect(backup.skipped, 0);
      final restored = Device(server);
      final preview = await restored.engine.previewBackup(backup.text);
      expect(await restored.engine.restore(preview), 3);
      for (final bucket in ['saved', 'later']) {
        final data = await restored.store.get(bucket, article.key);
        expect(Story.restore(data!).url, 'https://news.example/1');
      }

      await source.store.apply([bookmark(legacy)]);
      expect((await source.join()).skipped, 0);
      final other = Device(server);
      await other.join();
      expect(await other.store.ids('saved'), [article.key]);
      expect(await other.store.ids('later'), isEmpty);
      expect(server.file, isNot(contains('"byline":""')));
    });
  }

  test('S02 旧文件可省略空署名，保留有效署名并拒绝错误类型', () async {
    final target = Device(FakeDav());
    String backupWith(Object author) => jsonEncode({
      'version': 1,
      'entries': [
        {
          'bucket': 'saved',
          'id': story.key,
          'value': {
            'space': story.space,
            'card': {
              'id': story.id,
              'title': story.title,
              'url': story.url,
              'byline': author,
            },
          },
        },
      ],
    });
    final blank = await target.engine.previewBackup(backupWith('  '));
    expect(
      blank.additions.single.value!.record('card'),
      isNot(contains('byline')),
    );
    final signed = await target.engine.previewBackup(backupWith('编辑甲'));
    expect(signed.additions.single.value!.record('card')['byline'], '编辑甲');
    await expectLater(
      target.engine.previewBackup(backupWith(3)),
      problem('byline'),
    );
  });

  test('敏感订阅与文章地址不进入同步文件或本地备份', () async {
    final server = FakeDav();
    final phone = Device(server);
    final privateFeed = feed(
      url: 'https://news.example/private?token=sample',
      title: '私密订阅',
    );
    final privateStory = Story(feedId, {
      'id': 'private-story',
      'title': '私密文章',
      'url': 'https://news.example/post?sessionid=sample',
      'published_at': time,
    });
    final fragmentStory = Story(feedId, {
      'id': 'fragment-story',
      'title': '片段私密文章',
      'url': 'https://news.example/post#access_token=fragment-secret',
      'published_at': time,
    });
    await phone.write([
      feed(),
      privateFeed,
      bookmark(story),
      bookmark(privateStory),
      bookmark(fragmentStory),
    ]);
    expect((await phone.engine.status()).pending, 2);
    final exported = await phone.engine.backup();
    expect(exported.count, 2);
    expect(exported.skipped, 3);
    final report = await phone.join();
    expect(report.pending, 0);
    expect(report.skipped, 3);
    expect(server.writes, 1);
    for (final text in [exported.text, server.file!]) {
      expect(text, isNot(contains('token=sample')));
      expect(text, isNot(contains('sessionid=sample')));
      expect(text, isNot(contains('access_token=fragment-secret')));
      expect(text, isNot(contains('私密订阅')));
      expect(text, isNot(contains('私密文章')));
      expect(text, isNot(contains('片段私密文章')));
      expect(text, isNot(contains('私有摘要')));
      expect(text, isNot(contains('正文内容')));
      expect(text, isNot(contains('claim_url')));
    }
    expect(await phone.store.get('feeds', privateFeed.id), privateFeed.value);
  });

  test('备份预览区分新增冲突与未变，恢复仅更新允许字段', () async {
    final server = FakeDav();
    final source = Device(server);
    final target = Device(server);
    await source.store.apply([
      feed(title: '来自备份'),
      bookmark(story),
      bookmark(story, bucket: 'later'),
      const Mutation('settings', 'reader', {
        'theme': 'quiet',
        'compact': true,
        'refresh': false,
        'apiKey': 'secret',
      }),
    ]);
    final exported = await source.engine.backup();
    expect(exported.count, 4);
    expect(exported.skipped, 0);
    for (final private in [
      '私有摘要',
      '正文内容',
      'claim_url',
      '仅本机',
      'secret',
      'apiKey',
    ]) {
      expect(exported.text, isNot(contains(private)));
    }
    await target.store.apply([
      feed(title: '本机标题'),
      bookmark(story),
      const Mutation('settings', 'reader', {
        'refresh': false,
        'apiKey': '本机密钥',
      }),
    ]);
    final preview = await target.engine.previewBackup(exported.text);
    expect(preview.additions.map((item) => item.bucket), ['later']);
    expect(
      preview.conflicts.map((item) => item.bucket),
      unorderedEquals(['feeds', 'settings']),
    );
    expect(preview.unchanged.map((item) => item.bucket), ['saved']);
    expect(await target.engine.restore(preview), 1);
    expect(await target.title, '本机标题');
    expect(await target.store.ids('later'), [story.key]);
    expect(
      (await target.store.get('settings', 'reader'))!.str('theme'),
      isEmpty,
    );
    await expectLater(target.engine.restore(preview), problem('预览'));
    final replacing = await target.engine.previewBackup(exported.text);
    expect(await target.engine.restore(replacing, replaceConflicts: true), 2);
    expect(await target.title, '来自备份');
    expect((await target.store.get('feeds', feedId))!.str('local'), '仅本机');
    final settings = await target.store.get('settings', 'reader');
    expect(settings!.str('theme'), 'quiet');
    expect(settings.flag('compact'), isTrue);
    expect(settings.flag('refresh'), isFalse);
    expect(settings.str('apiKey'), '本机密钥');
    expect(server.requests, isEmpty);
  });

  test('损坏版本越权字段与伪造标识在写入前拒绝', () async {
    final server = FakeDav();
    final source = Device(server);
    final target = Device(server);
    await source.store.apply([feed(title: '备份标题')]);
    await target.store.apply([feed(title: '原数据')]);
    final exported = await source.engine.backup();
    final data = readObject(exported.text);
    final entry = data.objects('entries').single;
    final invalid = <String>[
      '',
      '[]',
      '{',
      jsonEncode({...data, 'version': 2}),
      jsonEncode({...data, 'credentials': 'secret'}),
      jsonEncode({
        ...data,
        'entries': [
          {...entry, 'admin': true},
        ],
      }),
      jsonEncode({
        ...data,
        'entries': [
          {...entry, 'id': 'feed-${'0' * 64}'},
        ],
      }),
    ];
    for (final text in invalid) {
      await expectLater(
        target.engine.previewBackup(text),
        throwsA(isA<UserProblem>()),
      );
      expect(await target.title, '原数据');
    }
    expect(server.requests, isEmpty);
  });

  test('已知撤稿不能通过备份恢复收藏', () async {
    final server = FakeDav();
    final source = Device(server);
    final target = Device(server);
    await source.store.apply([bookmark(story)]);
    final exported = await source.engine.backup();
    await target.store.put('gone/${story.space}', story.id, {
      'reason': '来源已撤回',
      'revision': 1,
    });
    final preview = await target.engine.previewBackup(exported.text);
    expect(preview.skipped, 1);
    expect(preview.additions, isEmpty);
    expect(await target.engine.restore(preview), 0);
    expect(await target.store.get('saved', story.key), isNull);
  });

  test('恢复事务失败完整回滚，本地变化使预览失效', () async {
    final server = FakeDav();
    final source = Device(server);
    final store = FailingStore();
    final target = Device(server, database: store);
    await source.store.apply([feed(title: '备份标题')]);
    await target.store.apply([feed(title: '原数据')]);
    final exported = await source.engine.backup();
    final preview = await target.engine.previewBackup(exported.text);
    store.fail = true;
    await expectLater(
      target.engine.restore(preview, replaceConflicts: true),
      throwsStateError,
    );
    expect(await target.title, '原数据');
    store.fail = false;
    await target.store.apply([feed(title: '本机变化')]);
    await expectLater(
      target.engine.restore(preview, replaceConflicts: true),
      problem('预览'),
    );
    expect(await target.title, '本机变化');
  });
}
