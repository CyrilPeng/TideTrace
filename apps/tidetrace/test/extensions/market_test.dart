import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/values.dart';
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
}
