import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/core/network.dart';
import 'package:tidetrace/core/updates.dart';
import 'package:tidetrace/core/values.dart';

Json release({String platform = 'windows', String version = '1.0.0'}) => {
  'platform': platform,
  'arch': 'x64',
  'version': version,
  'channel': 'direct',
  'releasedAt': '2027-01-02T00:00:00Z',
  'commit': 'b' * 40,
  'url': 'https://static.tidetrace.example/$version/windows.zip',
  'notesUrl': 'https://tidetrace.example/download/',
  'supportsDealLinks': true,
  'sha256': 'a' * 64,
  'size': 12345,
};

List<int> manifest(List<Json> releases) => utf8.encode(
  jsonEncode({
    'schemaVersion': 1,
    'revision': 3,
    'generatedAt': '2027-01-02T00:00:00Z',
    'releases': releases,
  }),
);

final class UpdateTransport implements Transport {
  final requests = <Uri>[];
  Json entry = release();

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
    return Download(200, Uint8List.fromList(manifest([entry])));
  }

  @override
  void dispose() {}
}

void main() {
  test('build identifiers are distinct without changing SemVer priority', () {
    final catalog = UpdateManifest.parse(
      manifest([release(version: '1.1.0+42'), release(version: '1.1.0+43')]),
    );
    final versions = catalog.releases.map((entry) => entry.version).toList();
    expect(versions.map((version) => version.toString()), [
      '1.1.0+42',
      '1.1.0+43',
    ]);
    expect(versions.first.compareTo(versions.last), 0);
  });

  test(
    'store installs only see updates on their distribution channel',
    () async {
      final transport = UpdateTransport();
      final service = UpdateService(
        transport,
        Uri.parse('https://tidetrace.example'),
      );
      Future<UpdateRelease?> check() => service.check(
        platform: 'windows',
        arch: 'x64',
        currentVersion: '0.9.0',
        channel: 'store',
      );
      expect(await check(), isNull);
      transport.entry = release()
        ..['channel'] = 'store'
        ..['url'] = 'https://store.tidetrace.example/product'
        ..remove('size')
        ..remove('sha256');
      expect((await check())?.channel, 'store');
    },
  );

  test(
    'parses a direct release and compares stable and prerelease versions',
    () {
      final parsed = UpdateManifest.parse(manifest([release()]));
      expect(parsed.revision, 3);
      expect(
        parsed.releases.single.version.compareTo(
          ClientVersion.parse('1.0.0-dev.1'),
        ),
        greaterThan(0),
      );
      expect(
        ClientVersion.parse('1.0.0').compareTo(ClientVersion.parse('1.0.0')),
        0,
      );
      expect(
        ClientVersion.parse(
          '1.0.0-dev.10',
        ).compareTo(ClientVersion.parse('1.0.0-dev.2')),
        greaterThan(0),
      );
    },
  );

  test(
    'rejects unknown fields, unsafe links, missing digests and duplicates',
    () {
      final unknown = release()..['unexpected'] = true;
      expect(
        () => UpdateManifest.parse(manifest([unknown])),
        throwsFormatException,
      );
      final query = release()
        ..['url'] =
            'https://static.tidetrace.example/1.0.0/windows.zip?token=x';
      expect(
        () => UpdateManifest.parse(manifest([query])),
        throwsFormatException,
      );
      final digest = release()..remove('sha256');
      expect(
        () => UpdateManifest.parse(manifest([digest])),
        throwsFormatException,
      );
      final unversioned = release()
        ..['url'] = 'https://static.tidetrace.example/latest.zip';
      expect(
        () => UpdateManifest.parse(manifest([unversioned])),
        throwsFormatException,
      );
      expect(
        () => UpdateManifest.parse(manifest([release(), release()])),
        throwsFormatException,
      );
      final state = release()..['state'] = 'public';
      expect(
        () => UpdateManifest.parse(manifest([state])),
        throwsFormatException,
      );
    },
  );

  test('requires catalog UTC precision and published release times', () {
    for (final timestamp in [
      '2027-01-01T00:00:00+00:00',
      '2027-01-01T00:00:00.01Z',
      '2027-01-02T00:00:00.001Z',
    ]) {
      final entry = release()..['releasedAt'] = timestamp;
      expect(
        () => UpdateManifest.parse(manifest([entry])),
        throwsFormatException,
      );
    }
    final valid = release()..['releasedAt'] = '2027-01-02T00:00:00.000Z';
    expect(UpdateManifest.parse(manifest([valid])).releases, hasLength(1));
  });

  test('rejects non-public download and release note destinations', () {
    for (final host in [
      '127.0.0.1',
      '[::1]',
      'localhost',
      'private.lan',
      'app.internal',
    ]) {
      for (final field in ['url', 'notesUrl']) {
        final entry = release()..[field] = 'https://$host/1.0.0/windows.zip';
        expect(
          () => UpdateManifest.parse(manifest([entry])),
          throwsFormatException,
        );
      }
    }
  });

  test('accepts store links only without direct package fields', () {
    final store = release(platform: 'ios')
      ..['arch'] = 'arm64'
      ..['channel'] = 'store'
      ..['url'] = 'https://apps.tidetrace.example/ios'
      ..remove('sha256')
      ..remove('size');
    final parsed = UpdateManifest.parse(manifest([store]));
    expect(parsed.releases.single.sha256, isNull);
    expect(parsed.releases.single.size, isNull);
    expect(
      () => UpdateManifest.parse(
        manifest([
          {...release(), 'channel': 'store'},
        ]),
      ),
      throwsFormatException,
    );
    expect(
      () => UpdateManifest.parse(
        manifest([
          {...store, 'sha256': null},
        ]),
      ),
      throwsFormatException,
    );
  });

  test(
    'checks only the matching platform and never downloads a package',
    () async {
      final transport = UpdateTransport();
      final service = UpdateService(
        transport,
        Uri.parse('https://tidetrace.example'),
      );
      final update = await service.check(
        platform: 'windows',
        arch: 'x64',
        currentVersion: '1.0.0-dev.1',
      );
      expect(update?.url.path, '/1.0.0/windows.zip');
      expect(
        await service.check(
          platform: 'windows',
          arch: 'x64',
          currentVersion: '1.0.0',
        ),
        isNull,
      );
      expect(
        await service.check(
          platform: 'android',
          arch: 'arm64',
          currentVersion: '0.9.0',
        ),
        isNull,
      );
      expect(transport.requests, hasLength(3));
      expect(
        transport.requests.every((uri) => uri.path == '/v1/releases.json'),
        isTrue,
      );
    },
  );

  test('matches concrete and universal release architectures', () async {
    expect(updateArchitectureMatches('x64', 'x64'), isTrue);
    expect(updateArchitectureMatches('x86_64 arm64', 'x64'), isTrue);
    expect(updateArchitectureMatches('x86_64 arm64', 'arm64'), isTrue);
    expect(updateArchitectureMatches('aarch64', 'arm64'), isTrue);
    expect(updateArchitectureMatches('arm64', 'x64'), isFalse);
    expect(updateArchitectureMatches('x64', 'riscv64'), isFalse);

    final transport = UpdateTransport();
    transport.entry = release()..['arch'] = 'x86_64 arm64';
    final update = await UpdateService(
      transport,
      Uri.parse('https://tidetrace.example'),
    ).check(platform: 'windows', arch: 'x64', currentVersion: '1.0.0-dev.1');
    expect(update, isNotNull);
  });
}
