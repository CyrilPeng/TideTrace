import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/store.dart';
import 'package:tidetrace/core/values.dart';
import 'package:tidetrace/sync/sync.dart';

import 'fixtures.dart';

class TrackingStore extends LocalStore {
  TrackingStore() : super(LocalStore.memory().executor);
  late SyncEngine engine;
  int calls = 0;

  @override
  Future<void> apply(Iterable<Mutation> updates) => transaction(() async {
    if (++calls > 30) throw StateError('重复回写');
    final changes = updates.toList();
    await super.apply(changes);
    await engine.track(changes);
  });
}

void main() {
  late FakeDav server;
  late Device phone;
  late Device desktop;

  setUp(() {
    server = FakeDav();
    phone = Device(server);
    desktop = Device(server);
  });

  for (final phoneFirst in [true, false]) {
    test('S03 双端离线新增与重放，手机先上传 = $phoneFirst', () async {
      await phone.write([bookmark(story)]);
      await desktop.write([feed()]);
      final first = phoneFirst ? phone : desktop;
      final second = phoneFirst ? desktop : phone;
      final preview = await first.engine.connect(directory);
      expect(preview.localOnly, hasLength(1));
      expect(preview.remoteOnly, isEmpty);
      expect(server.file, isNull);
      await expectLater(first.engine.sync(), problem('确认'));
      expect((await first.engine.confirm(preview)).pending, 0);
      final next = await second.engine.connect(directory);
      expect(next.localOnly, hasLength(1));
      expect(next.remoteOnly, hasLength(1));
      expect(
        (await second.store.list('saved')).length +
            (await second.store.list('feeds')).length,
        1,
      );
      await second.engine.confirm(next);
      for (final device in [first, second, first, second]) {
        final report = await device.engine.sync();
        expect(report.lastSuccess, isNotNull);
        expect(report.pending, 0);
        expect(report.conflicts, isEmpty);
        expect(await device.store.ids('saved'), [story.key]);
        expect(await device.store.ids('feeds'), [feedId]);
      }
      expect(server.writes, 2);
      expect(
        server.requests.map((uri) => uri.toString()),
        everyElement('https://vault.example/my/dav/tidetrace-sync.json'),
      );
      expect((await phone.store.get('feeds', feedId))!.strings('groups'), [
        '海洋',
        '观察',
      ]);
      expect((await desktop.store.get('feeds', feedId))!.str('local'), '仅本机');
      for (final field in ['仅本机', '私有摘要', '正文内容', 'claim_url']) {
        expect(server.file, isNot(contains(field)));
      }
    });
  }

  test('业务与待发一并回滚，挂在 apply 里的追踪去重且回放不会递归', () async {
    final store = TrackingStore();
    final device = Device(server, database: store);
    store.engine = device.engine;
    await expectLater(
      store.transaction<void>(() async {
        await store.apply([feed()]);
        throw StateError('回滚');
      }),
      throwsStateError,
    );
    expect((await device.engine.status()).pending, 0);
    expect(await device.title, isNull);
    await store.apply([feed(), feed(title: '新版')]);
    await store.apply([feed(title: '新版')]);
    expect((await device.engine.status()).pending, 1);
    await device.join();
    await phone.join();
    await phone.write([bookmark(story)]);
    await phone.engine.sync();
    expect((await device.engine.sync()).pending, 0);
    expect(await store.ids('saved'), [story.key]);
    await device.engine.sync();
    expect(server.writes, 2);
  });

  test('未记账的旧数据也先预览，期间本地或远端变化要求再确认', () async {
    await phone.store.apply([feed()]);
    final initial = await phone.engine.connect(directory);
    expect(initial.localOnly.single.id, feedId);
    await phone.write([feed(title: '刚编辑')]);
    await expectLater(phone.engine.confirm(initial), problem('预览'));
    expect(server.writes, 0);
    final retry = await phone.engine.preview();
    await desktop.write([bookmark(story)]);
    await desktop.join();
    await expectLater(phone.engine.confirm(retry), problem('预览'));
    expect(await phone.store.ids('saved'), isEmpty);
    await phone.engine.confirm(await phone.engine.preview());
    expect(await phone.title, '刚编辑');
    expect(await phone.store.ids('saved'), [story.key]);
  });

  for (final switchAccount in [false, true]) {
    test('S03 切换${switchAccount ? '账户' : '目录'}只合并当前内容，保留各自的历史', () async {
      final other = FakeDav();
      final destination = switchAccount
          ? directory
          : Uri.parse('https://vault.example/other');
      final user = switchAccount ? 'bob' : 'alice';
      final second = SyncEngine(phone.store, other);
      Future<SyncPreview> preview() => second.connect(
        destination,
        username: user,
        password: 'test-password',
      );

      await phone.store.apply([feed()]);
      final initial = await phone.engine.connect(
        directory,
        username: 'alice',
        password: 'test-password',
      );
      await phone.engine.confirm(initial);
      final original = server.file!;
      final oldOp = readObject(original).objects('operations').single.str('op');
      phone.engine.disconnect();
      final first = await preview();
      expect(first.localOnly.single.id, feedId);
      expect(other.writes, 0);
      second.disconnect();

      await phone.write([feed(title: '仅旧目标的中间版本')]);
      await phone.write([feed(title: '当前名称')]);
      final cancelled = await preview();
      expect(cancelled.localOnly.single.title, '当前名称');
      expect((await phone.engine.status()).pending, 2);
      second.disconnect();
      expect((await phone.engine.status()).pending, 2);
      expect(other.writes, 0);

      await second.confirm(await preview());
      final uploaded = readObject(other.file!).objects('operations').single;
      expect(uploaded['parents'], isEmpty);
      expect(uploaded.str('op'), isNot(oldOp));
      expect(uploaded.record('value').str('title'), '当前名称');
      expect(other.file, isNot(contains('仅旧目标的中间版本')));
      expect(server.file, original);
      expect((await second.status()).pending, 0);

      await phone.store.apply([feed(title: '再次编辑')]);
      await second.sync();
      final reader = Device(other);
      await reader.engine.confirm(
        await reader.engine.connect(
          destination,
          username: user,
          password: 'new',
        ),
      );
      expect(await reader.title, '再次编辑');
      expect(other.file, isNot(contains(oldOp)));

      await phone.store.apply([Mutation.remove('feeds', feedId)]);
      await second.sync();
      await reader.engine.sync();
      expect(await reader.title, isNull);
      expect(server.file, original);

      await phone.store.apply([feed(title: '重新添加')]);
      final reopened = SyncEngine(phone.store, server);
      final returning = await reopened.connect(
        Uri.parse('$directory/'),
        username: 'alice',
        password: 'rotated',
      );
      expect(returning.conflicts, isEmpty);
      await reopened.confirm(returning);
      expect(server.file, contains('仅旧目标的中间版本'));
      expect(server.file, isNot(contains(uploaded.str('op'))));
      await desktop.engine.confirm(
        await desktop.engine.connect(
          directory,
          username: 'alice',
          password: 'pw',
        ),
      );
      expect(await desktop.title, '重新添加');
    });
  }

  test('S03 首次 PUT 丢回执后换目录，重试原目录仍沿用操作标识', () async {
    await phone.store.apply([feed()]);
    server.loseReceipt = true;
    await expectLater(phone.join(), problem('重试'));
    final original = server.file!;
    final other = FakeDav();
    final second = SyncEngine(phone.store, other);
    final next = Uri.parse('https://vault.example/other');
    await second.confirm(await second.connect(next));
    expect(other.file, isNotNull);
    expect(other.file, isNot(original));
    await phone.join();
    expect(server.file, original);
    expect(server.writes, 1);
    expect((await phone.engine.status()).pending, 0);
  });

  test('S03 预览失效维持原目标，切换后旧会话须重新确认', () async {
    await phone.write([feed()]);
    await phone.join();
    final original = server.file;
    final other = FakeDav();
    final second = SyncEngine(phone.store, other);
    final destination = Uri.parse('https://vault.example/other');
    final preview = await second.connect(destination);
    await phone.write([feed(title: '预览后的变更')]);
    await expectLater(second.confirm(preview), problem('预览'));
    expect((await phone.engine.status()).pending, 1);
    expect(other.writes, 0);
    await second.confirm(await second.preview());
    await phone.write([feed(title: '新目录中的变更')]);
    await expectLater(phone.engine.sync(), problem('确认'));
    expect(server.file, original);
    expect((await second.status()).pending, 1);
    await second.sync();
    expect(other.file, contains('新目录中的变更'));
  });

  test('旧版同址账户用远端历史核对归属，预览保留未上传的删除', () async {
    await desktop.write([feed()]);
    await desktop.join();
    final operation = readObject(server.file!).objects('operations').single;
    final key = stableId('feeds\n$feedId');
    final oldSession = {
      'directory': directory.toString(),
      'present': true,
      'revision': 1,
      'operations': [operation.str('op')],
    };
    await phone.store.apply([
      Mutation('sync/state', 'session', oldSession),
      Mutation('sync/items', key, {
        'bucket': 'feeds',
        'id': feedId,
        'heads': [operation.str('op')],
        'value': operation['value'],
      }),
    ]);
    final other = FakeDav();
    final second = SyncEngine(phone.store, other);
    final empty = await second.connect(
      directory,
      username: 'bob',
      password: 'pw',
    );
    expect(empty.localOnly, isEmpty);
    await second.confirm(empty);
    expect(other.writes, 0);
    final preview = await phone.engine.connect(
      directory,
      username: 'alice',
      password: 'pw',
    );
    expect(preview.localOnly.single.deleted, isTrue);
    expect(await phone.store.get('sync/state', 'session'), oldSession);
    await phone.engine.confirm(preview);
    await desktop.engine.sync();
    expect(await desktop.title, isNull);
    expect(await phone.title, isNull);
    expect(other.writes, 0);
  });

  test('旧版已知操作只有部分留在原目录时拒绝回退', () async {
    await desktop.write([feed()]);
    await desktop.join();
    final original = server.file!;
    final operation = readObject(original).objects('operations').single;
    await phone.store.put('sync/state', 'session', {
      'directory': directory.toString(),
      'present': true,
      'revision': 2,
      'operations': [operation.str('op'), 'missing'],
    });
    await expectLater(phone.engine.connect(directory), problem('回退'));
    expect(server.file, original);
    expect(await phone.title, isNull);
  });

  test('S03 已确认的删除、冲突和回退检查只属于原账户', () async {
    await phone.write([feed(), bookmark(story)]);
    await phone.join();
    final initial = server.file!;
    await desktop.join();
    await phone.write([Mutation.remove('saved', story.key), feed(title: '本机')]);
    await desktop.write([feed(title: '另一设备')]);
    await desktop.engine.sync();
    expect((await phone.engine.sync()).conflicts, hasLength(1));

    final other = FakeDav();
    final second = SyncEngine(phone.store, other);
    final preview = await second.connect(
      directory,
      username: 'bob',
      password: 'pw',
    );
    expect(preview.localOnly.single.id, feedId);
    expect(preview.conflicts, isEmpty);
    expect((await phone.engine.status()).conflicts, hasLength(1));
    expect((await second.confirm(preview)).conflicts, isEmpty);
    expect(
      readObject(other.file!).objects('operations').single.str('id'),
      feedId,
    );
    expect(other.file, isNot(contains(story.key)));
    server.file = initial;
    await expectLater(phone.engine.connect(directory), problem('回退'));
  });

  test('S03 提交被另一设备抢先，重取远端后条件写入', () async {
    await desktop.join();
    await phone.join();
    await phone.write([bookmark(story)]);
    await desktop.write([feed()]);
    server.beforeWrite = () async {
      await phone.engine.sync();
    };
    final report = await desktop.engine.sync();
    expect(report.pending, 0);
    expect(server.writes, 3);
    await phone.engine.sync();
    expect(await phone.title, '潮汐');
    expect(await desktop.store.ids('saved'), [story.key]);
    await desktop.write([feed(title: '重试')]);
    server.races = 10;
    await expectLater(desktop.engine.sync(), problem('重试'));
    expect((await desktop.engine.status()).pending, 1);
    server.races = 0;
    expect((await desktop.engine.sync()).pending, 0);
  });

  test('S03 已上传但回执丢失，重开后按原操作去重', () async {
    await phone.join();
    await phone.write([feed()]);
    server.loseReceipt = true;
    await expectLater(phone.engine.sync(), problem('重试'));
    final persisted = server.file;
    expect(persisted, isNotNull);
    expect((await phone.engine.status()).pending, 1);
    phone.engine.disconnect();
    phone.engine = SyncEngine(phone.store, server);
    expect((await phone.engine.status()).pending, 1);
    expect((await phone.join()).pending, 0);
    expect(server.file, persisted);
    expect(server.writes, 1);
  });

  test('S03 读取故障与虚假写成功都保留待发，确认后才清除', () async {
    await phone.join();
    await phone.write([feed()]);
    for (final status in [401, 403, 302, 500, 503, 206]) {
      server.failure = status;
      await expectLater(phone.engine.sync(), throwsA(isA<UserProblem>()));
      expect(server.writes, 0);
      expect((await phone.engine.status()).pending, 1);
    }
    server.failure = null;
    server.ignoreWrite = true;
    await expectLater(phone.engine.sync(), problem('重试'));
    expect((await phone.engine.status()).pending, 1);
    expect(await phone.title, '潮汐');
    server.ignoreWrite = false;
    expect((await phone.engine.sync()).pending, 0);
  });

  test('S03 PUT 途中继续编辑同一条目，迟到的回执不能清掉后续操作', () async {
    await phone.join();
    await phone.write([feed()]);
    server.beforeWrite = () => phone.write([feed(title: '传输期间')]);
    expect((await phone.engine.sync()).pending, 1);
    expect(await phone.title, '传输期间');
    expect((await phone.engine.sync()).pending, 0);
    await desktop.join();
    expect(await desktop.title, '传输期间');
  });

  test('S03 旧设备重连后遵守删除记录，显式重新订阅才恢复', () async {
    await desktop.write([feed()]);
    await desktop.join();
    await phone.join();
    phone.engine.disconnect();
    await desktop.write([Mutation.remove('feeds', feedId)]);
    await desktop.engine.sync();
    expect((await phone.join()).conflicts, isEmpty);
    expect(await phone.title, isNull);
    await phone.engine.sync();
    expect(await desktop.title, isNull);
    await phone.write([feed(title: '主动恢复')]);
    await phone.engine.sync();
    await desktop.engine.sync();
    expect(await desktop.title, '主动恢复');
  });

  for (final keepDeleted in [true, false]) {
    test('S03 并发编辑与删除可恢复，确认删除 = $keepDeleted', () async {
      await phone.write([feed()]);
      await phone.join();
      await desktop.join();
      await phone.write([Mutation.remove('feeds', feedId)]);
      await desktop.write([feed(title: '离线修订')]);
      final first = keepDeleted ? phone : desktop;
      final second = keepDeleted ? desktop : phone;
      await first.engine.sync();
      final conflict = (await second.engine.sync()).conflicts.single;
      expect(conflict.versions, hasLength(2));
      expect(
        conflict.versions.singleWhere((option) => !option.deleted).title,
        '离线修订',
      );
      await first.engine.sync();
      final saved = (await first.engine.status()).conflicts.single;
      final choice = saved.versions.singleWhere(
        (option) => option.deleted == keepDeleted,
      );
      await first.engine.resolve(saved, choice.op);
      await expectLater(first.engine.resolve(saved, choice.op), problem('变化'));
      expect((await first.engine.sync()).conflicts, isEmpty);
      expect((await second.engine.sync()).conflicts, isEmpty);
      for (final device in [phone, desktop]) {
        expect(await device.title, keepDeleted ? isNull : '离线修订');
      }
    });
  }

  test('相同初始键内容不同先展示冲突，保留两次编辑直到选择', () async {
    await phone.write([feed(title: '甲')]);
    await desktop.write([feed(title: '乙')]);
    await phone.join();
    final preview = await desktop.engine.connect(directory);
    expect(preview.conflicts.single.id, feedId);
    await desktop.engine.confirm(preview);
    final conflict = (await phone.engine.sync()).conflicts.single;
    expect(
      conflict.versions.map((item) => item.title),
      unorderedEquals(['甲', '乙']),
    );
    await phone.engine.resolve(
      conflict,
      conflict.versions.singleWhere((item) => item.title == '乙').op,
    );
    await phone.engine.sync();
    expect((await desktop.engine.sync()).conflicts, isEmpty);
    expect(await phone.title, '乙');
  });

  test('拒绝远端丢失、错误版本、回退、弱 ETag 及损坏内容', () async {
    await phone.write([feed()]);
    await phone.join();
    final original = server.file!;
    await phone.write([feed(title: '新版本')]);
    await phone.engine.sync();
    server.weak = true;
    await expectLater(phone.engine.sync(), problem('版本'));
    server.weak = false;
    for (final invalid in [
      null,
      '',
      '[]',
      '{',
      jsonEncode({...readObject(original), 'version': 2}),
      original,
    ]) {
      server.file = invalid;
      await expectLater(phone.engine.sync(), throwsA(isA<UserProblem>()));
      expect(await phone.title, '新版本');
      expect(server.writes, 2);
    }
  });

  test('退出取消在途请求，丢弃迟到的读取结果并停止网络', () async {
    await phone.join();
    await desktop.write([feed()]);
    await desktop.join();
    final started = Completer<void>();
    final release = Completer<void>();
    server.beforeRead = () async {
      started.complete();
      await release.future;
    };
    final result = phone.engine.sync();
    await started.future;
    phone.engine.disconnect();
    expect(server.token!.isCancelled, isTrue);
    release.complete();
    await expectLater(result, problem('断开'));
    expect(await phone.title, isNull);
    final count = server.requests.length;
    await expectLater(phone.engine.sync(), problem('连接'));
    expect(server.requests.length, count);
  });
}
