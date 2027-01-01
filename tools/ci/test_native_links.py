import contextlib
import io
import json
from pathlib import Path
import tempfile
import unittest

from client_config import ClientConfigError
import native_links


class NativeLinksTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        for name, count in native_links.TARGETS.items():
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(
                '\n'.join([f'applinks:{native_links.PLACEHOLDER}'] * count) + '\n',
                encoding='utf-8',
            )

    def tearDown(self):
        self.temporary.cleanup()

    def test_all_platform_declarations_use_the_same_validated_host(self):
        self.assertEqual(native_links.configure(self.root, 'https://news.tidetrace.dev:443/'), 'news.tidetrace.dev')
        for name, count in native_links.TARGETS.items():
            text = (self.root / name).read_text(encoding='utf-8')
            self.assertEqual(text.count('applinks:news.tidetrace.dev'), count)
            self.assertNotIn(native_links.PLACEHOLDER, text)

    def test_partial_or_preconfigured_files_are_not_modified(self):
        target = self.root / 'ios/Runner/Runner.entitlements'
        target.write_text('applinks:unexpected.invalid\n', encoding='utf-8')
        before = {name: (self.root / name).read_bytes() for name in native_links.TARGETS}
        with self.assertRaises(ClientConfigError):
            native_links.configure(self.root, 'https://news.tidetrace.dev')
        self.assertEqual(before, {name: (self.root / name).read_bytes() for name in native_links.TARGETS})

    def test_rejects_ip_nondefault_port_and_example_site(self):
        for origin in ('https://8.8.8.8', 'https://news.tidetrace.dev:8443', 'https://tidetrace.example'):
            with self.subTest(origin=origin), self.assertRaises(ClientConfigError):
                native_links.configure(self.root, origin)

    def test_cli_requires_structured_site_define(self):
        defines = self.root / 'defines.json'
        defines.write_text(json.dumps({'TIDETRACE_SITE': 42}), encoding='utf-8')
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as result:
            native_links.main(['--defines', str(defines), '--root', str(self.root / 'missing')])
        self.assertEqual(result.exception.code, 2)


if __name__ == '__main__':
    unittest.main()
