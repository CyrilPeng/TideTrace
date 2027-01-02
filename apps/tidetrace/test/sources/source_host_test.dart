import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/sources/source_sdk.dart';

void main() {
  group('repository and installation boundaries', () {
    test(
      'starts empty and only installs a concrete repository release',
      () async {
        final host = SourceHost(hostVersion: '1.0.0');
        final transport = SourceFixtures.transport();
        final client = SourceRepositoryClient(transport);
        expect(host.repositories, isEmpty);
        expect(host.installed, isEmpty);
        await expectLater(
          host.prepareInstall('missing', 'synthetic-json', '1.0.0', client),
          throwsA(_code('NOT_FOUND')),
        );

        final direct = SourceFixtures.definition('json');
        final preview = await SourceReader(
          transport,
        ).debugList(direct, grantedDomains: direct.manifest.domains);
        expect(preview.stories, hasLength(2));
        expect(host.installed, isEmpty);

        await host.addRepository(
          Uri.parse(SourceFixtures.repositoryUri),
          client,
        );
        final plan = await host.prepareInstall(
          'synthetic-lab',
          'synthetic-json',
          '1.0.0',
          client,
        );
        final installed = host.confirmInstall(
          plan,
          confirmed: true,
          grantedDomains: {SourceFixtures.contentOrigin},
        );
        expect(host.installed, [installed]);
        expect(installed.space, startsWith('source-'));
        expect(installed.space, isNot(startsWith('source-official')));
      },
    );

    test('requires domain consent and rejects stale plans', () async {
      final host = SourceHost(hostVersion: '1.0.0');
      final client = SourceRepositoryClient(SourceFixtures.transport());
      await host.addRepository(Uri.parse(SourceFixtures.repositoryUri), client);
      final plan = await host.prepareInstall(
        'synthetic-lab',
        'synthetic-json',
        '1.0.0',
        client,
      );
      expect(
        () => host.confirmInstall(plan, confirmed: true),
        throwsA(_code('CONSENT')),
      );
      expect(host.installed, isEmpty);
      host.confirmInstall(
        plan,
        confirmed: true,
        grantedDomains: {SourceFixtures.contentOrigin},
      );
      expect(
        () => host.confirmInstall(
          plan,
          confirmed: true,
          grantedDomains: const {},
        ),
        throwsA(_code('STALE')),
      );
    });

    test(
      'keeps the old version after incompatible or unapproved updates',
      () async {
        final client = SourceRepositoryClient(
          SourceFixtureTransport(_upgradeFiles()),
        );
        final host = SourceHost(hostVersion: '1.0.0');
        await host.addRepository(
          Uri.parse(SourceFixtures.repositoryUri),
          client,
        );
        final first = await host.prepareInstall(
          'synthetic-lab',
          'synthetic-json',
          '1.0.0',
          client,
        );
        host.confirmInstall(
          first,
          confirmed: true,
          grantedDomains: {SourceFixtures.contentOrigin},
        );

        final addedDomain = await host.prepareInstall(
          'synthetic-lab',
          'synthetic-json',
          '1.1.0',
          client,
        );
        expect(addedDomain.addedDomains, {'https://new.example'});
        expect(
          () => host.confirmInstall(
            addedDomain,
            confirmed: true,
            grantedDomains: {SourceFixtures.contentOrigin},
          ),
          throwsA(_code('CONSENT')),
        );
        expect(host.installed.single.definition.version.text, '1.0.0');
        await expectLater(
          host.prepareInstall(
            'synthetic-lab',
            'synthetic-json',
            '2.0.0',
            client,
          ),
          throwsA(_code('COMPATIBILITY')),
        );
        expect(host.installed.single.definition.version.text, '1.0.0');

        final upgraded = host.confirmInstall(
          addedDomain,
          confirmed: true,
          grantedDomains: {'https://new.example'},
        );
        expect(upgraded.definition.version.text, '1.1.0');
        expect(
          host
              .previousVersion('synthetic-lab', 'synthetic-json')!
              .definition
              .version
              .text,
          '1.0.0',
        );
      },
    );

    for (final field in ['list_script', 'detail_script']) {
      test(
        'rejects malformed $field before replacing a working script',
        () async {
          final transport = SourceFixtureTransport(
            _runtimeUpgradeFiles(id: 'synthetic-script', invalidField: field),
          );
          final client = SourceRepositoryClient(transport);
          final host = SourceHost(hostVersion: '1.0.0');
          final repository = await host.addRepository(
            Uri.parse(SourceFixtures.repositoryUri),
            client,
          );
          Future<SourceInstallPlan> prepare(String version) =>
              host.prepareInstall(
                repository.id,
                'synthetic-script',
                version,
                client,
              );

          final first = await prepare('1.0.0');
          host.confirmInstall(
            first,
            confirmed: true,
            grantedDomains: first.addedDomains,
          );
          final before = host.toJson();
          await expectLater(
            prepare('1.1.0'),
            throwsA(
              isA<SourceProblem>()
                  .having((error) => error.code, 'code', 'SCRIPT')
                  .having((error) => error.field, 'field', field),
            ),
          );
          expect(host.toJson(), before);
          expect(
            transport.requests.every((uri) => uri.host == 'repo.example'),
            isTrue,
          );
          final restored = SourceHost(
            hostVersion: '1.0.0',
            state: host.toJson(),
          );
          final installed = restored.installed.single;
          expect(installed.definition.version.text, '1.0.0');
          final reader = SourceReader(transport);
          final page = await reader.list(installed);
          final detail = await reader.detail(installed, page.stories.first);
          expect(detail.hasDetail, isTrue);
        },
      );
    }

    test('does not silently upgrade declarative rules to script', () async {
      final client = SourceRepositoryClient(
        SourceFixtureTransport(_runtimeUpgradeFiles()),
      );
      final host = SourceHost(hostVersion: '1.0.0');
      await host.addRepository(Uri.parse(SourceFixtures.repositoryUri), client);
      final first = await host.prepareInstall(
        'synthetic-lab',
        'synthetic-json',
        '1.0.0',
        client,
      );
      host.confirmInstall(
        first,
        confirmed: true,
        grantedDomains: {SourceFixtures.contentOrigin},
      );
      final update = await host.prepareInstall(
        'synthetic-lab',
        'synthetic-json',
        '1.1.0',
        client,
      );
      expect(update.runtimeEscalation, isTrue);
      expect(
        () => host.confirmInstall(update, confirmed: true),
        throwsA(_code('CONSENT')),
      );
      expect(host.installed.single.definition.manifest.runtime, 'json');
      host.confirmInstall(update, confirmed: true, allowRuntimeChange: true);
      expect(host.installed.single.definition.manifest.runtime, 'script');
    });

    test(
      'rejects definition substitution and repository identity moves',
      () async {
        final files = SourceFixtures.files();
        files['https://repo.example/sources/synthetic-json.json'] = utf8.encode(
          jsonEncode(SourceFixtures.definitionJson('script')),
        );
        final client = SourceRepositoryClient(SourceFixtureTransport(files));
        final host = SourceHost(hostVersion: '1.0.0');
        await host.addRepository(
          Uri.parse(SourceFixtures.repositoryUri),
          client,
        );
        await expectLater(
          host.prepareInstall(
            'synthetic-lab',
            'synthetic-json',
            '1.0.0',
            client,
          ),
          throwsA(_code('DIGEST')),
        );

        const movedUri = 'https://other.example/index.json';
        final original = SourceFixtures.files()[SourceFixtures.repositoryUri]!;
        final movedClient = SourceRepositoryClient(
          SourceFixtureTransport({movedUri: original}),
        );
        await expectLater(
          host.addRepository(Uri.parse(movedUri), movedClient),
          throwsA(_code('IDENTITY')),
        );
        expect(
          host.repositories.single.index.toString(),
          SourceFixtures.repositoryUri,
        );
      },
    );

    test(
      'repository refresh cannot omit installed or previous versions',
      () async {
        final files = _upgradeFiles();
        final client = SourceRepositoryClient(SourceFixtureTransport(files));
        final host = SourceHost(hostVersion: '1.0.0');
        await host.addRepository(
          Uri.parse(SourceFixtures.repositoryUri),
          client,
        );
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
                : {'https://new.example'},
          );
        }
        final available = host.repositories.single.bytes;
        final original = utf8.decode(files[SourceFixtures.repositoryUri]!);
        for (final missing in ['1.0.0', '1.1.0']) {
          final index = jsonDecode(original) as Map<String, dynamic>;
          (index['sources']! as List).removeWhere(
            (item) => item['version'] == missing,
          );
          files[SourceFixtures.repositoryUri] = utf8.encode(jsonEncode(index));
          await expectLater(
            host.addRepository(Uri.parse(SourceFixtures.repositoryUri), client),
            throwsA(_code('NOT_FOUND')),
          );
          expect(host.repositories.single.bytes, available);
          expect(host.installed.single.definition.version.text, '1.1.0');
          expect(host.installed.single.previous!.version.text, '1.0.0');
        }
      },
    );

    test('reserved manifest identities are rejected', () {
      for (final id in ['official', 'sample', 'feed']) {
        expect(
          () => SourceDefinition.fromJson(
            SourceFixtures.definitionJson('json', id: id),
          ),
          throwsA(_code('IDENTITY')),
        );
      }
    });
  });
}

Matcher _code(String code) =>
    isA<SourceProblem>().having((error) => error.code, 'code', code);

Map<String, List<int>> _upgradeFiles() {
  final files = SourceFixtures.files();
  final versions = [
    SourceFixtures.definitionJson('json'),
    SourceFixtures.definitionJson(
      'json',
      version: '1.1.0',
      domains: [SourceFixtures.contentOrigin, 'https://new.example'],
    ),
    SourceFixtures.definitionJson('json', version: '2.0.0', sdkVersion: 2),
  ];
  final releases = <Map<String, Object>>[];
  for (final definition in versions) {
    final bytes = utf8.encode(jsonEncode(definition));
    final path = 'sources/synthetic-json-${definition['version']}.json';
    files['https://repo.example/$path'] = bytes;
    releases.add({
      'id': 'synthetic-json',
      'version': definition['version']!,
      'path': path,
      'sha256': sha256.convert(bytes).toString(),
    });
  }
  files[SourceFixtures.repositoryUri] = utf8.encode(
    jsonEncode({
      'kind': 'source',
      'schema_version': 1,
      'repository_id': 'synthetic-lab',
      'name': '合成来源实验室',
      'sources': releases,
    }),
  );
  return files;
}

Map<String, List<int>> _runtimeUpgradeFiles({
  String id = 'synthetic-json',
  String? invalidField,
}) {
  final files = SourceFixtures.files();
  final definition = SourceFixtures.definitionJson(
    'script',
    id: id,
    version: '1.1.0',
  );
  if (invalidField != null) definition[invalidField] = 'return ;';
  final bytes = utf8.encode(jsonEncode(definition));
  files['https://repo.example/sources/$id-1.1.0.json'] = bytes;
  final index =
      jsonDecode(utf8.decode(files[SourceFixtures.repositoryUri]!))
          as Map<String, dynamic>;
  (index['sources']! as List).add({
    'id': id,
    'version': '1.1.0',
    'path': 'sources/$id-1.1.0.json',
    'sha256': sha256.convert(bytes).toString(),
  });
  files[SourceFixtures.repositoryUri] = utf8.encode(jsonEncode(index));
  return files;
}
