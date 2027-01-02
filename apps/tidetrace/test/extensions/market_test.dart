import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/network.dart';
import 'package:tidetrace/core/store.dart';
import 'package:tidetrace/core/values.dart';
import 'package:tidetrace/extensions/extension_controller.dart';
import 'package:tidetrace/extensions/plugin_sdk.dart';

final indexBytes = File('assets/market/index.json').readAsBytesSync();
Json snapshot() => readObject(utf8.decode(indexBytes));
List<int> encode(Json value) => utf8.encode(jsonEncode(value));
List<int> asset(MarketEntry entry) =>
    File('assets/market/${entry.artifact}').readAsBytesSync();
PluginHost market({Json? state}) => PluginHost(
  platform: 'windows',
  testMarket: true,
  developerMode: true,
  state: state,
);

const productionId = 'candidate.citation';
const productionEvidence = 'https://example.invalid/reviews/synthetic';

List<int> productionArtifact(String version) {
  final source = snapshot()
      .objects('plugins')
      .singleWhere(
        (entry) =>
            entry.str('artifact') == 'artifacts/demo.byline/$version.json',
      );
  final project = readObject(
    File('assets/market/${source.str('artifact')}').readAsStringSync(),
  );
  final manifest = project.record('manifest');
  manifest['id'] = productionId;
  manifest['name'] = '合成引用工具';
  manifest['author'] = '合成测试作者';
  manifest['changes'] = '仅用于客户端生产协议测试。';
  return encode(project);
}

List<int> productionIndex({bool withdrawn = false}) {
  final entries = <Json>[];
  for (final (position, version) in ['1.0.0', '1.1.0'].indexed) {
    final bytes = productionArtifact(version);
    final project = readObject(utf8.decode(bytes));
    final isWithdrawn = withdrawn && version == '1.1.0';
    final reason = isWithdrawn ? '合成撤回，不是真实市场事件。' : '合成审核，不是真实审批。';
    final revision = position == 0 ? 2 : (withdrawn ? 5 : 4);
    entries.add({
      'manifest': project['manifest'],
      'status': isWithdrawn ? 'withdrawn' : 'approved',
      if (!isWithdrawn) 'artifact': 'artifacts/$productionId/$version.json',
      'sha256': crypto.sha256.convert(bytes).toString(),
      'size': bytes.length,
      'reason': reason,
      'review': {
        'revision': revision,
        'action': isWithdrawn ? 'withdrawn' : 'approved',
        'actor': 'synthetic-reviewer',
        'evidence': productionEvidence,
        'sha256': crypto.sha256.convert(bytes).toString(),
        'reason': reason,
      },
    });
  }
  return encode({
    'schemaVersion': 1,
    'channel': 'production',
    'revision': withdrawn ? 5 : 4,
    'plugins': entries,
  });
}

PluginHost production({Json? state, bool enabled = true}) =>
    PluginHost(platform: 'windows', productionMarket: enabled, state: state);

MarketEntry productionEntry(PluginHost host, String version) => host
    .entriesFor('production')
    .singleWhere((entry) => entry.manifest.version == version);

class MarketTransport implements Transport {
  MarketTransport(this.index, this.artifacts);

  final List<int> index;
  final Map<String, List<int>> artifacts;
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
    final bytes = address.path == '/index.json'
        ? index
        : artifacts[address.path.substring(1)];
    if (bytes == null) return Download(404, Uint8List(0));
    return Download(200, Uint8List.fromList(bytes));
  }

  @override
  void dispose() {}
}

Matcher problem(String code) =>
    throwsA(isA<PluginProblem>().having((error) => error.code, 'code', code));

void confirm(PluginHost host, PluginPlan plan) {
  host.install(plan, confirmed: true, allow: plan.added);
}

PluginPlan byline(PluginHost host, String version, {bool rollback = false}) {
  final entry = host.entries.singleWhere(
    (entry) =>
        entry.manifest.id == 'demo.byline' && entry.manifest.version == version,
  );
  return host.prepareMarket(entry, asset(entry), rollback: rollback);
}

void main() {
  const key = 'test:demo.byline';
  test('X02 显式测试频道，原始索引与全部已批准制品跨五端核对', () {
    final closed = PluginHost(platform: 'android');
    expect(() => closed.refresh(indexBytes), problem('CHANNEL'));
    for (final platform in PluginManifest.platformsV1) {
      final host = PluginHost(platform: platform, testMarket: true)
        ..refresh(indexBytes);
      expect(host.revision, 15);
      expect(host.entries, hasLength(6));
      for (final entry in host.entries) {
        if (entry.status == 'withdrawn') {
          expect(entry.artifact, isNull);
          expect(() => host.prepareMarket(entry, []), problem('WITHDRAWN'));
          continue;
        }
        final plan = host.prepareMarket(entry, asset(entry));
        expect(plan.project.digest, entry.sha256);
        expect(plan.project.bytes, hasLength(entry.size));
        if (entry.manifest.kind == 'theme') {
          confirm(host, plan);
          expect(host.theme(plan.key), contains('seed'));
        } else {
          expect(plan.project.sampleShares(), hasLength(2));
        }
      }
      expect(host.candidates('demo.byline').first.manifest.version, '1.1.0');
    }
  });

  test('X02 权限逐项确认，拒绝扩权保留原版，回退收回署名', () {
    final host = market()..refresh(indexBytes);
    final first = byline(host, '1.0.0');
    expect(
      () => host.install(first, confirmed: false, allow: first.added),
      problem('CONSENT'),
    );
    expect(host.installed, isEmpty);
    confirm(host, first);
    final upgrade = byline(host, '1.1.0');
    expect(upgrade.added, ['article.author']);
    expect(
      () => host.install(upgrade, confirmed: true, allow: []),
      problem('CONSENT'),
    );
    expect(host.installed.single.manifest.version, '1.0.0');
    expect(
      host.share(
        key,
        title: '{author}',
        author: '私密',
        url: 'https://example.org',
      ),
      '《{author}》\nhttps://example.org',
    );
    confirm(host, upgrade);
    expect(
      host.share(key, title: '标题', url: 'https://example.org'),
      '《标题》\nhttps://example.org',
    );
    expect(
      host.share(key, title: '标题', author: '林舟', url: 'https://example.org'),
      '《标题》\n作者：林舟\nhttps://example.org',
    );
    expect(() => byline(host, '1.0.0'), problem('UNAVAILABLE'));
    final rollback = byline(host, '1.0.0', rollback: true);
    expect(rollback.removed, ['article.author']);
    confirm(host, rollback);
    expect(host.installed.single.grants, isNot(contains('article.author')));
    host.disable(key);
    expect(
      () => host.share(key, title: '标题', url: 'https://example.org'),
      problem('DISABLED'),
    );
    expect(host.prepareEnable(key).added, hasLength(2));
    host.remove(key);
    expect(host.installed, isEmpty);
  });

  test('X02 撤回使旧计划失效，离线恢复、重放旧索引都保留停用状态', () {
    final host = market()..refresh(indexBytes);
    final plan = byline(host, '1.1.0');
    confirm(host, plan);
    final old = byline(host, '1.0.0', rollback: true);
    final next = snapshot()..['revision'] = 16;
    final record = next
        .objects('plugins')
        .singleWhere((item) => item.str('sha256') == plan.project.digest);
    record
      ..remove('artifact')
      ..['status'] = 'withdrawn'
      ..['reason'] = '撤回演练';
    host.refresh(encode(next));
    expect(() => confirm(host, old), problem('STALE'));
    final restored = market(state: readObject(jsonEncode(host.toJson())));
    expect(restored.installed.single.enabled, isFalse);
    expect(restored.installed.single.reason, contains('撤回演练'));
    expect(restored.installed.single.grants, isEmpty);
    expect(() => restored.prepareEnable(key), problem('WITHDRAWN'));
    expect(() => restored.refresh(indexBytes), problem('STALE'));
    final revived = snapshot()..['revision'] = 17;
    expect(() => restored.refresh(encode(revived)), problem('WITHDRAWN'));
    expect(restored.available, isFalse);
    restored.refresh(encode(next));
    expect(
      restored
          .candidates('demo.byline', rollback: true)
          .single
          .manifest
          .version,
      '1.0.0',
    );
    final fallback = byline(restored, '1.0.0', rollback: true);
    expect(fallback.added, hasLength(2));
    confirm(restored, fallback);
    expect(restored.installed.single.enabled, isTrue);
  });

  test('X02 换包、同修订变更、遗漏历史和路径越界都不覆盖安全副本', () {
    final host = market()..refresh(indexBytes);
    confirm(host, byline(host, '1.0.0'));
    final entry = host.candidates('demo.byline').single;
    final changed = [...asset(entry)]..[0] = 32;
    expect(() => host.prepareMarket(entry, changed), problem('DIGEST'));
    final stale = snapshot();
    stale.objects('plugins').first['reason'] = '换理由';
    expect(() => host.refresh(encode(stale)), problem('STALE'));
    final missing = snapshot()..['revision'] = 16;
    (missing['plugins'] as List).removeAt(0);
    expect(() => host.refresh(encode(missing)), problem('MISSING'));
    final swap = snapshot()..['revision'] = 16;
    swap.objects('plugins').first['sha256'] = '0' * 64;
    expect(() => host.refresh(encode(swap)), problem('SWAP'));
    final path = snapshot()..['revision'] = 16;
    path.objects('plugins').first['artifact'] = '../other.json';
    expect(() => host.refresh(encode(path)), problem('PATH'));
    expect(host.available, isFalse);
    expect(() => host.candidates('demo.byline'), problem('OFFLINE'));
    final restored = market(state: readObject(jsonEncode(host.toJson())));
    expect(
      restored.share(key, title: '合成', url: 'https://example.org'),
      '《合成》\nhttps://example.org',
    );
    expect(restored.revision, 15);
    final other = PluginHost(
      platform: 'android',
      version: '2.0.0',
      testMarket: true,
      state: host.toJson(),
    );
    expect(other.installed.single.enabled, isFalse);
    expect(other.installed.single.grants, isEmpty);
  });

  test('X02 隔离损坏的安装项，保留其他授权及双频道撤回历史', () {
    PluginHost open([Json? state]) => PluginHost(
      platform: 'windows',
      testMarket: true,
      productionMarket: true,
      developerMode: true,
      state: state,
    );

    final host = open()
      ..refresh(indexBytes)
      ..refresh(productionIndex(), channel: 'production');
    confirm(host, byline(host, '1.0.0'));
    final official = host.prepareMarket(
      productionEntry(host, '1.1.0'),
      productionArtifact('1.1.0'),
    );
    confirm(host, official);
    final local = host.prepareLocal(PluginProject.create('theme'));
    confirm(host, local);
    host.refresh(productionIndex(withdrawn: true), channel: 'production');
    final state = host.toJson();
    final records = state.objects('installed');
    for (final damaged in [
      {...records[1], 'digest': '0' * 64},
      {...records[1], 'source': '%%%'},
      {...records[1], 'version': '9.0.0'},
      null,
    ]) {
      final restored = open({
        ...state,
        'installed': [records.first, damaged, records.last],
      });
      expect(restored.installed.map((item) => item.key), [key, local.key]);
      expect(restored.installed.every((item) => item.enabled), isTrue);
      expect(
        () => restored.prepareEnable(official.key),
        problem('UNAVAILABLE'),
      );
      final reopened = open(restored.toJson());
      expect(reopened.revision, 15);
      expect(reopened.revisionFor('production'), 5);
      expect(productionEntry(reopened, '1.1.0').withdrawn, isTrue);
      expect(
        () => reopened.refresh(productionIndex(), channel: 'production'),
        problem('STALE'),
      );
      final revived = readObject(utf8.decode(productionIndex()))
        ..['revision'] = 6;
      expect(
        () => reopened.refresh(encode(revived), channel: 'production'),
        problem('WITHDRAWN'),
      );
    }
    final conflicting = open({
      ...state,
      'installed': [
        ...records,
        {...records.first, 'grants': []},
      ],
    });
    expect(() => conflicting.prepareEnable(key), problem('UNAVAILABLE'));
    expect(conflicting.theme(local.key), contains('seed'));
    for (final field in ['index', 'productionIndex']) {
      expect(() => open({...state, field: '%%%'}), problem('STATE'));
    }
  });

  test('X02 同名本地身份单独授权、离线重开、关闭再开启开发者模式', () {
    final host = market()..refresh(indexBytes);
    final approved = byline(host, '1.0.0');
    confirm(host, approved);
    final local = host.importZip(approved.project.toZip());
    expect(local.key, 'local:demo.byline');
    expect(local.added, approved.added);
    confirm(host, local);
    final restored = market(state: host.toJson());
    expect(restored.installed, hasLength(2));
    expect(restored.installed.every((item) => item.enabled), isTrue);
    restored.developerMode = false;
    expect(() => restored.prepareLocal(local.project), problem('DEVELOPER'));
    expect(
      restored.installed.singleWhere((item) => item.local).enabled,
      isFalse,
    );
    expect(
      restored.installed.singleWhere((item) => !item.local).enabled,
      isTrue,
    );
    restored.developerMode = true;
    expect(restored.prepareEnable(local.key).added, local.added);
  });

  test('X03 生产频道审批、权限与同名测试和本地身份完全隔离', () {
    final host = PluginHost(
      platform: 'windows',
      testMarket: true,
      productionMarket: true,
      developerMode: true,
    );
    final productionData = readObject(utf8.decode(productionIndex()));
    final testRecord = {
      ...productionData.objects('plugins').first..remove('review'),
    };
    final testData = snapshot()
      ..['revision'] = 16
      ..['plugins'] = [testRecord];
    host
      ..refresh(encode(testData))
      ..refresh(productionIndex(), channel: 'production');
    final official = host.prepareMarket(
      productionEntry(host, '1.0.0'),
      productionArtifact('1.0.0'),
    );
    expect(official.key, 'production:$productionId');
    expect(official.review?.evidence, productionEvidence);
    expect(
      () => host.install(official, confirmed: true, allow: []),
      problem('CONSENT'),
    );
    confirm(host, official);
    final testing = host.prepareMarket(
      host.entriesFor('test').single,
      productionArtifact('1.0.0'),
    );
    confirm(host, testing);
    final local = host.importZip(official.project.toZip());
    confirm(host, local);
    expect(host.installed.map((item) => item.key), {
      'production:$productionId',
      'test:$productionId',
      'local:$productionId',
    });
    host.disable(official.key);
    expect(
      host.share(testing.key, title: '测试', url: 'https://example.org'),
      contains('测试'),
    );
    expect(host.installed.singleWhere((item) => item.local).enabled, isTrue);
  });

  test('X03 生产撤回不可复活，可回退且恢复后继续防倒退', () {
    final host = production()
      ..refresh(productionIndex(), channel: 'production');
    confirm(
      host,
      host.prepareMarket(
        productionEntry(host, '1.0.0'),
        productionArtifact('1.0.0'),
      ),
    );
    final upgrade = host.prepareMarket(
      productionEntry(host, '1.1.0'),
      productionArtifact('1.1.0'),
    );
    expect(upgrade.added, ['article.author']);
    confirm(host, upgrade);
    final oldPlan = host.prepareMarket(
      productionEntry(host, '1.0.0'),
      productionArtifact('1.0.0'),
      rollback: true,
    );
    final withdrawn = productionIndex(withdrawn: true);
    host.refresh(withdrawn, channel: 'production');
    expect(host.installed.single.enabled, isFalse);
    expect(() => confirm(host, oldPlan), problem('STALE'));
    final restored = production(state: host.toJson());
    expect(restored.installed.single.grants, isEmpty);
    expect(
      () => restored.prepareEnable('production:$productionId'),
      problem('WITHDRAWN'),
    );
    expect(
      () => restored.refresh(productionIndex(), channel: 'production'),
      problem('STALE'),
    );
    final revived = readObject(utf8.decode(withdrawn));
    revived['revision'] = 6;
    final risky = revived
        .objects('plugins')
        .singleWhere(
          (entry) => entry.record('manifest').str('version') == '1.1.0',
        );
    risky['status'] = 'approved';
    risky['artifact'] = 'artifacts/$productionId/1.1.0.json';
    risky.record('review')['action'] = 'approved';
    expect(
      () => restored.refresh(encode(revived), channel: 'production'),
      problem('WITHDRAWN'),
    );
    restored.refresh(withdrawn, channel: 'production');
    final rollback = restored.prepareMarket(
      productionEntry(restored, '1.0.0'),
      productionArtifact('1.0.0'),
      rollback: true,
    );
    confirm(restored, rollback);
    expect(restored.installed.single.enabled, isTrue);
    final withoutProduction = production(
      state: restored.toJson(),
      enabled: false,
    );
    expect(withoutProduction.installed.single.enabled, isFalse);
    expect(withoutProduction.toJson(), contains('productionIndex'));
  });

  test('X03 生产撤回事件须晚于批准与已知历史，允许跳过修订', () {
    final index = readObject(utf8.decode(productionIndex()));
    final entry = index.objects('plugins').first;
    index['plugins'] = [entry];
    index['revision'] = 3;
    final host = production()..refresh(encode(index), channel: 'production');
    index['revision'] = 5;
    final later = production()..refresh(encode(index), channel: 'production');

    index['revision'] = 4;
    entry.remove('artifact');
    entry['status'] = 'withdrawn';
    final review = entry.record('review');
    review['action'] = 'withdrawn';
    expect(
      () => host.refresh(encode(index), channel: 'production'),
      problem('REVIEW'),
    );
    expect(host.revisionFor('production'), 3);
    review['revision'] = 3;
    host.refresh(encode(index), channel: 'production');
    expect(productionEntry(host, '1.0.0').withdrawn, isTrue);

    index['revision'] = 7;
    review['revision'] = 4;
    expect(
      () => later.refresh(encode(index), channel: 'production'),
      problem('REVIEW'),
    );
    review['revision'] = 5;
    later.refresh(encode(index), channel: 'production');
    expect(productionEntry(later, '1.0.0').withdrawn, isTrue);
  });

  test('X03 生产索引和分享入口拒绝 demo 命名空间，测试市场仍可使用', () {
    final index = readObject(utf8.decode(productionIndex()));
    final entry = index.objects('plugins').first;
    entry.record('manifest')['id'] = 'demo.brief';
    entry['artifact'] = 'artifacts/demo.brief/1.0.0.json';
    expect(
      () => production().refresh(encode(index), channel: 'production'),
      problem('ID'),
    );
    final origin = PluginMarket.officialProductionOrigin;
    final transport = MarketTransport(indexBytes, const {});
    final official = PluginMarket.production(transport, origin);
    final link = origin.resolve('?id=demo.brief');
    expect(official.linkedId(link), isNull);
    expect(official.linkedId(origin.resolve('?id=demo.tools.share')), isNull);
    expect(
      official.linkedId(origin.resolve('?id=demoapp.brief')),
      'demoapp.brief',
    );
    expect(PluginMarket(transport, origin).linkedId(link), 'demo.brief');
    final host = market()..refresh(indexBytes);
    expect(host.candidates('demo.brief').single.manifest.version, '1.0.0');
  });

  test('X03 生产审核记录必填且不可换摘要、动作或静默改写', () {
    final missing = readObject(utf8.decode(productionIndex()));
    missing.objects('plugins').first.remove('review');
    expect(
      () => production().refresh(encode(missing), channel: 'production'),
      problem('SHAPE'),
    );
    final wrongDigest = readObject(utf8.decode(productionIndex()));
    wrongDigest.objects('plugins').first.record('review')['sha256'] = '0' * 64;
    expect(
      () => production().refresh(encode(wrongDigest), channel: 'production'),
      problem('REVIEW'),
    );
    expect(
      () => production(
        enabled: false,
      ).refresh(productionIndex(), channel: 'production'),
      problem('CHANNEL'),
    );
    expect(() => market().refresh(productionIndex()), problem('CHANNEL'));
    final host = production()
      ..refresh(productionIndex(), channel: 'production');
    final changed = readObject(utf8.decode(productionIndex()));
    changed['revision'] = 5;
    changed.objects('plugins').first.record('review')['actor'] = 'changed';
    expect(
      () => host.refresh(encode(changed), channel: 'production'),
      problem('REVIEW'),
    );
    final swapped = readObject(utf8.decode(productionIndex()));
    swapped['revision'] = 5;
    final swappedEntry = swapped.objects('plugins').first;
    swappedEntry['sha256'] = '0' * 64;
    swappedEntry.record('review')['sha256'] = '0' * 64;
    expect(
      () => host.refresh(encode(swapped), channel: 'production'),
      problem('SWAP'),
    );
    final missingHistory = readObject(utf8.decode(productionIndex()));
    missingHistory['revision'] = 5;
    (missingHistory['plugins'] as List).removeAt(0);
    expect(
      () => host.refresh(encode(missingHistory), channel: 'production'),
      problem('MISSING'),
    );
  });

  test('X02 审核地址拒绝空查询、片段和用户信息，允许路径中的编码字符', () {
    final host = production()
      ..refresh(productionIndex(), channel: 'production');
    final plan = host.prepareMarket(
      productionEntry(host, '1.1.0'),
      productionArtifact('1.1.0'),
    );
    confirm(host, plan);
    final next = readObject(utf8.decode(productionIndex(withdrawn: true)));
    final review = next.objects('plugins').last.record('review');
    for (final evidence in [
      '$productionEvidence?',
      '$productionEvidence#',
      '$productionEvidence?#',
      '$productionEvidence?ref=1',
      '$productionEvidence#note',
      'https://@example.invalid/reviews/synthetic',
    ]) {
      review['evidence'] = evidence;
      expect(
        () => host.refresh(encode(next), channel: 'production'),
        problem('EVIDENCE'),
        reason: evidence,
      );
      expect(host.revisionFor('production'), 4);
    }
    review['evidence'] = '$productionEvidence/note@2%3F%23';
    host.refresh(encode(next), channel: 'production');
    expect(host.installed.single.enabled, isFalse);
    expect(host.installed.single.grants, isEmpty);
  });

  test('X03 生产在线入口固定官方 HTTPS origin 并只请求索引内制品', () async {
    final transport = MarketTransport(productionIndex(), {
      'artifacts/$productionId/1.0.0.json': productionArtifact('1.0.0'),
      'artifacts/$productionId/1.1.0.json': productionArtifact('1.1.0'),
    });
    expect(
      () => PluginMarket.production(
        transport,
        Uri.parse('https://third-party.example/'),
      ),
      problem('URL'),
    );
    expect(
      () => PluginMarket.production(
        transport,
        Uri.parse('http://plugins.tidetrace.example/'),
      ),
      problem('URL'),
    );
    final market = PluginMarket.production(
      transport,
      PluginMarket.officialProductionOrigin,
    );
    final host = production();
    await market.refresh(host);
    final plan = await market.prepare(host, productionEntry(host, '1.0.0'));
    confirm(host, plan);
    expect(transport.requests, [
      Uri.parse('https://plugins.tidetrace.example/index.json'),
      Uri.parse(
        'https://plugins.tidetrace.example/artifacts/$productionId/1.0.0.json',
      ),
    ]);
  });

  test('X02 停用、移除或关闭开发者模式后默认分享回到内置方式', () async {
    final store = LocalStore.memory();
    addTearDown(store.close);
    final transport = MarketTransport(indexBytes, const {});
    final host = market();
    final project = PluginProject.create('share');
    final local = host.prepareLocal(project);
    confirm(host, local);
    final state = host.toJson();
    state.objects('installed').single['digest'] = '0' * 64;
    await store.put('extensionState', 'host', state);
    await store.put('extensionState', 'preferences', {
      'developerMode': true,
      'activeShare': local.key,
    });
    final controller = await ExtensionController.load(store, transport, null);
    addTearDown(controller.dispose);
    expect(controller.activeShare, isNull);
    expect(controller.host.installed, isEmpty);
    Future<void> selectLocal() async {
      final plan = controller.host.prepareLocal(project);
      expect(plan.added, project.manifest.permissions);
      await controller.install(plan, plan.added);
      expect(controller.activeShare, isNull);
      await controller.selectShare(plan.key);
      expect(controller.activeShare, plan.key);
    }

    await selectLocal();
    await controller.disable(local.key);
    expect(controller.activeShare, isNull);
    await selectLocal();
    await controller.remove(local.key);
    expect(controller.activeShare, isNull);
    await selectLocal();
    await controller.setDeveloperMode(false);
    expect(controller.activeShare, isNull);
    final reopened = await ExtensionController.load(store, transport, null);
    addTearDown(reopened.dispose);
    expect(reopened.activeShare, isNull);
    expect(reopened.host.installed.single.grants, isEmpty);
    expect(
      () => reopened.host.share(
        local.key,
        title: '合成',
        url: 'https://example.org',
      ),
      problem('DISABLED'),
    );
  });

  test('X02 默认分享离线可用，撤回后即时失效，重启后保留撤回', () async {
    final store = LocalStore.memory();
    addTearDown(store.close);
    final index = List<int>.of(productionIndex());
    final transport = MarketTransport(index, const {});
    Future<ExtensionController> load() async {
      final controller = await ExtensionController.load(
        store,
        transport,
        PluginMarket.officialProductionOrigin,
      );
      addTearDown(controller.dispose);
      return controller;
    }

    final controller = await load();
    final host = controller.host;
    final plan = host.prepareMarket(
      productionEntry(host, '1.1.0'),
      productionArtifact('1.1.0'),
    );
    await controller.install(plan, plan.added);
    await controller.selectShare(plan.key);
    host.offline();
    expect(controller.activeShare, plan.key);
    index
      ..clear()
      ..addAll(productionIndex(withdrawn: true));
    await controller.refresh(channel: 'production');
    expect(controller.activeShare, isNull);
    expect(host.installed.single.grants, isEmpty);
    index.clear();
    final reopened = await load();
    expect(reopened.activeShare, isNull);
    expect(reopened.host.revisionFor('production'), 5);
    expect(reopened.host.installed.single.enabled, isFalse);
  });

  test('X03 控制器仅从匹配的编译配置开启生产市场', () async {
    final store = LocalStore.memory();
    addTearDown(store.close);
    final transport = MarketTransport(productionIndex(), const {});
    final controller = await ExtensionController.load(
      store,
      transport,
      PluginMarket.officialProductionOrigin,
    );
    addTearDown(controller.dispose);
    expect(controller.hasProductionMarket, isTrue);
    expect(controller.host.availableFor('production'), isTrue);
    expect(controller.testMarket, isFalse);
    expect(transport.requests.single.path, '/index.json');

    final otherTransport = MarketTransport(productionIndex(), const {});
    final other = await ExtensionController.load(
      store,
      otherTransport,
      Uri.parse('https://third-party.example/'),
    );
    addTearDown(other.dispose);
    expect(other.hasProductionMarket, isFalse);
    expect(other.market?.channel, 'test');
    expect(other.testMarket, isFalse);
    expect(otherTransport.requests, isEmpty);
  });
}
