import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/sources/source_sdk.dart';

void main() {
  test(
    'round-trips repository bytes, install grants, enabled and previous',
    () async {
      final original = await _upgradedHost();
      original.disable('synthetic-lab', 'synthetic-json');
      final saved = jsonDecode(jsonEncode(original.toJson())) as Json;
      final restored = SourceHost(hostVersion: '1.0.0', state: saved);

      expect(restored.repositories, hasLength(1));
      expect(
        restored.repositories.single.bytes,
        original.repositories.single.bytes,
      );
      expect(
        restored.repositories.single.index,
        original.repositories.single.index,
      );
      final current = restored.installed.single;
      expect(
        current.definition.bytes,
        original.installed.single.definition.bytes,
      );
      expect(current.grantedDomains, {SourceFixtures.contentOrigin});
      expect(current.enabled, isFalse);
      expect(current.previous, isNotNull);
      expect(current.previous!.version.text, '1.0.0');
      expect(
        current.previous!.bytes,
        original.installed.single.previous!.bytes,
      );
      expect(restored.toJson(), saved);
    },
  );

  test('rejects tampered current or previous definition bytes', () async {
    final host = await _upgradedHost();
    for (final previous in [false, true]) {
      final saved = host.toJson();
      final install = (saved['installed']! as List).single as Json;
      final target = previous ? install['previous']! as Json : install;
      final bytes = base64Decode(target['definition']! as String);
      bytes[bytes.length - 2] ^= 1;
      target['definition'] = base64Encode(bytes);
      expect(
        () => SourceHost(hostVersion: '1.0.0', state: saved),
        throwsA(_code('DIGEST')),
      );
    }
  });

  test('missing repository releases restore artifacts as disabled', () async {
    final host = await _upgradedHost();
    for (final missing in ['1.0.0', '1.1.0']) {
      final saved = jsonDecode(jsonEncode(host.toJson())) as Json;
      final repository = (saved['repositories']! as List).single as Json;
      final index =
          jsonDecode(utf8.decode(base64Decode(repository['bytes']! as String)))
              as Json;
      (index['sources']! as List).removeWhere(
        (item) => item['version'] == missing,
      );
      final bytes = utf8.encode(jsonEncode(index));
      repository['bytes'] = base64Encode(bytes);
      repository['digest'] = sha256.convert(bytes).toString();

      final restored = SourceHost(hostVersion: '1.0.0', state: saved);
      final installed = restored.installed.single;
      expect(installed.enabled, isFalse);
      expect(
        installed.definition.bytes,
        host.installed.single.definition.bytes,
      );
      expect(installed.previous!.bytes, host.installed.single.previous!.bytes);
      expect(
        restored.previousVersion('synthetic-lab', 'synthetic-json'),
        isNull,
      );
      if (missing == '1.1.0') {
        expect(
          () => restored.enable('synthetic-lab', 'synthetic-json'),
          throwsA(_code('NOT_FOUND')),
        );
      }
    }
  });

  test(
    'rejects changed grants, repository binding and compatibility',
    () async {
      final host = await _upgradedHost();
      final grants = host.toJson();
      (((grants['installed']! as List).single as Json)['grants']! as List).add(
        'https://evil.example',
      );
      expect(
        () => SourceHost(hostVersion: '1.0.0', state: grants),
        throwsA(_code('CONSENT')),
      );

      final binding = host.toJson();
      ((binding['installed']! as List).single as Json)['repository_id'] =
          'other';
      expect(
        () => SourceHost(hostVersion: '1.0.0', state: binding),
        throwsA(_code('IDENTITY')),
      );

      expect(
        () => SourceHost(hostVersion: '0.9.0', state: host.toJson()),
        throwsA(_code('COMPATIBILITY')),
      );
    },
  );

  test('rejects unknown fields and duplicate repository identities', () async {
    final host = await _upgradedHost();
    final unknown = host.toJson();
    unknown['unexpected'] = true;
    expect(
      () => SourceHost(hostVersion: '1.0.0', state: unknown),
      throwsA(_code('STATE')),
    );

    final duplicate = host.toJson();
    final repositories = duplicate['repositories']! as List;
    repositories.add(Map<String, String>.from(repositories.single as Map));
    expect(
      () => SourceHost(hostVersion: '1.0.0', state: duplicate),
      throwsA(_code('IDENTITY')),
    );
  });
}

typedef Json = Map<String, dynamic>;

Matcher _code(String code) =>
    isA<SourceProblem>().having((error) => error.code, 'code', code);

Future<SourceHost> _upgradedHost() async {
  final files = SourceFixtures.files();
  final current = SourceFixtures.definitionJson('json', version: '1.1.0');
  final currentBytes = utf8.encode(jsonEncode(current));
  files['https://repo.example/sources/synthetic-json-1.1.0.json'] =
      currentBytes;
  final index =
      jsonDecode(utf8.decode(files[SourceFixtures.repositoryUri]!)) as Json;
  (index['sources']! as List).add({
    'id': 'synthetic-json',
    'version': '1.1.0',
    'path': 'sources/synthetic-json-1.1.0.json',
    'sha256': sha256.convert(currentBytes).toString(),
  });
  files[SourceFixtures.repositoryUri] = utf8.encode(jsonEncode(index));

  final client = SourceRepositoryClient(SourceFixtureTransport(files));
  final host = SourceHost(hostVersion: '1.0.0');
  await host.addRepository(Uri.parse(SourceFixtures.repositoryUri), client);
  for (final version in ['1.0.0', '1.1.0']) {
    final plan = await host.prepareInstall(
      'synthetic-lab',
      'synthetic-json',
      version,
      client,
    );
    host.confirmInstall(
      plan,
      confirmed: true,
      grantedDomains: version == '1.0.0'
          ? {SourceFixtures.contentOrigin}
          : const {},
    );
  }
  return host;
}
