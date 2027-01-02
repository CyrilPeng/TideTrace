import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/store.dart';
import 'package:tidetrace/core/values.dart';

import 'fixtures.dart';

void main() {
  test('S02/S03 允许一万条，新增一条时拒绝导出和覆盖远端', () async {
    final server = FakeDav();
    final device = Device(server);
    await device.store.apply([
      for (var index = 0; index < 10000; index++)
        feed(url: 'https://news.example/$index'),
    ]);
    final backup = await device.engine.backup();
    expect(backup.count, 10000);
    expect(utf8.encode(backup.text).length, lessThan(4 * 1024 * 1024));
    await device.join();
    final original = server.file!;
    expect(readObject(original).objects('operations'), hasLength(10000));
    await device.write([feed()]);
    await expectLater(device.engine.backup(), problem('数量'));
    await expectLater(device.engine.sync(), problem('数量'));
    expect(server.writes, 1);
    expect(server.file == original, isTrue);
    expect((await device.engine.status()).pending, 1);
    expect(await device.title, '潮汐');
  });

  test('S02/S03 少于四百万字符但超过 4 MiB 时在写入前拒绝', () async {
    final server = FakeDav();
    final device = Device(server);
    await device.write([feed()]);
    await device.join();
    final original = server.file!;
    final groups = [
      for (var index = 0; index < 256; index++) '$index${'潮' * 120}',
    ];
    final changes = <Mutation>[];
    for (var index = 0; index < 48; index++) {
      final entry = feed(url: 'https://news.example/$index');
      changes.add(
        Mutation('feeds', entry.id, {...entry.value!, 'groups': groups}),
      );
    }
    await device.store.apply(changes);
    await expectLater(device.engine.backup(), problem('大小'));
    await expectLater(device.engine.sync(), problem('大小'));
    expect(server.writes, 1);
    expect(server.file, original);
    expect((await device.engine.status()).pending, 0);
    expect(await device.store.ids('feeds'), hasLength(49));
  });
}
