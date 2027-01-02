import contextlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest import mock

import client_config


COMMIT = '0123456789abcdef0123456789abcdef01234567'


class ClientConfigTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        self.pubspec = self.root / 'pubspec.yaml'
        self.pubspec.write_text('name: tidetrace\nversion: 1.0.0-dev.1+42\n', encoding='utf-8')

    def tearDown(self):
        self.temporary.cleanup()

    def config(self, mode=client_config.SAMPLE, values=None):
        return client_config.build_config(mode, self.pubspec, COMMIT, values)

    def test_version_excludes_build_number_and_preserves_prerelease(self):
        config = self.config()
        self.assertEqual(config['TIDETRACE_VERSION'], '1.0.0-dev.1')
        self.assertEqual(config['TIDETRACE_COMMIT'], COMMIT)

    def test_stable_version_without_build_number(self):
        self.pubspec.write_text('version: 2.3.4\n', encoding='utf-8')
        self.assertEqual(self.config()['TIDETRACE_VERSION'], '2.3.4')

    def test_offline_sample_has_no_service_defines_and_ignores_repository_environment(self):
        output = self.root / 'client.json'
        environment = {
            'CLIENT_REPO_API': 'https://api.tidetrace.example',
            'CLIENT_REPO_SITE': 'https://tidetrace.example',
        }
        with mock.patch.dict(os.environ, environment, clear=True):
            with contextlib.redirect_stdout(io.StringIO()):
                client_config.main([
                    '--mode', 'sample', '--pubspec', str(self.pubspec),
                    '--commit', COMMIT, '--output', str(output),
                ])
        self.assertEqual(json.loads(output.read_text(encoding='utf-8')), {
            'TIDETRACE_COMMIT': COMMIT,
            'TIDETRACE_VERSION': '1.0.0-dev.1',
        })

    def test_configured_lab_accepts_required_and_optional_public_origins(self):
        config = self.config(client_config.CONFIGURED_LAB, {
            'CLIENT_REPO_API': 'https://api.tidetrace.dev/',
            'CLIENT_REPO_SITE': 'https://tidetrace.dev',
            'CLIENT_REPO_FEEDBACK': 'https://feedback.tidetrace.dev:443/',
            'CLIENT_REPO_MARKET': '',
            'CLIENT_REPO_UPDATES': 'https://8.8.8.8/',
        })
        self.assertEqual(config['TIDETRACE_API'], 'https://api.tidetrace.dev')
        self.assertEqual(config['TIDETRACE_SITE'], 'https://tidetrace.dev')
        self.assertEqual(config['TIDETRACE_FEEDBACK'], 'https://feedback.tidetrace.dev:443')
        self.assertEqual(config['TIDETRACE_UPDATES'], 'https://8.8.8.8')
        self.assertNotIn('TIDETRACE_MARKET', config)

    def test_configured_update_channel(self):
        values = {
            'CLIENT_REPO_API': 'https://api.tidetrace.dev',
            'CLIENT_REPO_SITE': 'https://tidetrace.dev',
            'CLIENT_REPO_UPDATE_CHANNEL': 'store',
        }
        config = self.config(client_config.CONFIGURED_LAB, values)
        self.assertEqual(config['TIDETRACE_UPDATE_CHANNEL'], 'store')
        self.assertNotIn('TIDETRACE_UPDATE_CHANNEL', self.config(client_config.SAMPLE, values))
        values['CLIENT_REPO_UPDATE_CHANNEL'] = 'unknown'
        with self.assertRaises(client_config.ClientConfigError):
            self.config(client_config.CONFIGURED_LAB, values)

    def test_configured_lab_requires_api_and_site(self):
        for missing in ('CLIENT_REPO_API', 'CLIENT_REPO_SITE'):
            values = {
                'CLIENT_REPO_API': 'https://api.tidetrace.dev',
                'CLIENT_REPO_SITE': 'https://tidetrace.dev',
            }
            values[missing] = ''
            with self.subTest(missing=missing), self.assertRaisesRegex(
                client_config.ClientConfigError, 'Missing required repository variable'
            ):
                self.config(client_config.CONFIGURED_LAB, values)

    def test_rejects_non_root_and_unsafe_urls(self):
        invalid = (
            'http://api.tidetrace.dev',
            'https://api.tidetrace.dev/v1',
            'https://api.tidetrace.dev/?x=1',
            'https://api.tidetrace.dev?',
            'https://api.tidetrace.dev/#fragment',
            'https://api.tidetrace.dev#',
            'https://user:password@api.tidetrace.dev',
            ' https://api.tidetrace.dev',
            'https://api.tidetrace.dev\nMALICIOUS=value',
            'https://api.tidetrace.dev\\@evil.test',
            'https://api.tidetrace.dev:invalid',
        )
        for value in invalid:
            with self.subTest(value=value), self.assertRaises(client_config.ClientConfigError):
                client_config.public_https_origin(value, 'TIDETRACE_API')

    def test_rejects_example_local_and_non_public_addresses(self):
        invalid = (
            'https://api.tidetrace.example',
            'https://localhost',
            'https://service.local',
            'https://intranet',
            'https://127.0.0.1',
            'https://10.0.0.8',
            'https://192.168.1.2',
            'https://169.254.169.254',
            'https://[::1]',
            'https://[fc00::1]',
        )
        for value in invalid:
            with self.subTest(value=value), self.assertRaises(client_config.ClientConfigError):
                client_config.public_https_origin(value, 'TIDETRACE_API')

    def test_rejects_malformed_versions_and_commit_injection(self):
        for version in ('1.0', '1.0.0+0', '1.0.0-dev.1+1;id', '01.0.0+1'):
            self.pubspec.write_text(f'version: {version}\n', encoding='utf-8')
            with self.subTest(version=version), self.assertRaises(client_config.ClientConfigError):
                self.config()
        self.pubspec.write_text('version: 1.0.0+1\n', encoding='utf-8')
        for commit in ('short', COMMIT + '\nEVIL=value', 'g' * 40):
            with self.subTest(commit=commit), self.assertRaises(client_config.ClientConfigError):
                client_config.build_config(client_config.SAMPLE, self.pubspec, commit)

    def test_json_output_is_data_not_shell_source(self):
        output = self.root / 'defines.json'
        with contextlib.redirect_stdout(io.StringIO()):
            client_config.main([
                '--mode', 'sample', '--pubspec', str(self.pubspec),
                '--commit', COMMIT, '--output', str(output),
            ])
        raw = output.read_text(encoding='utf-8')
        self.assertTrue(raw.startswith('{'))
        self.assertNotIn('$(', raw)
        self.assertNotIn('`', raw)
        self.assertEqual(set(json.loads(raw)), {'TIDETRACE_VERSION', 'TIDETRACE_COMMIT'})


if __name__ == '__main__':
    unittest.main()
