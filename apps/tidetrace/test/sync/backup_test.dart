import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/edition.dart';
import 'package:tidetrace/core/store.dart';
import 'package:tidetrace/core/values.dart';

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
