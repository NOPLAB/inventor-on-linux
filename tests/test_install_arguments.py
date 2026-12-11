# SPDX-License-Identifier: MIT
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from tests import ROOT, scratch


class InstallArguments(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory(dir=scratch())
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        tools = self.root / 'tools/bin'
        tools.mkdir(parents=True)
        fake = tools / 'python3'
        fake.write_text(f'#!{sys.executable}\n' + '''import json
import os
import sys
print(json.dumps([os.environ['WINEPREFIX'], *sys.argv[2:]]))
''')
        fake.chmod(0o700)
        self.prefix = str(self.root / 'Wine Prefix')
        self.env = dict(os.environ, INVENTOR_PREFIX=self.prefix, INVENTOR_STATE_DIR=str(self.root),
                        INVENTOR_CONFIG=str(self.root / 'no-config'), INVENTOR_RUNNER=str(self.root / 'runner'),
                        INVENTOR_MEDIA_TOOLS=str(tools.parent))

    def install(self, *args):
        return subprocess.run(['bash', str(ROOT / 'scripts/install-cached-media.sh'), *args],
                              env=self.env, capture_output=True, text=True, check=False)

    def test_allows_documented_controls_in_both_value_forms(self):
        for values in (('--from', '2', '--only', '2,4', '--app', 'inventor'),
                       ('--from=2', '--only=2,4', '--app=inventor')):
            with self.subTest(values=values):
                result = self.install('--dry-run', '--redo', *values)
                self.assertEqual(result.returncode, 0, result.stderr)
                argv = json.loads(result.stdout)
                self.assertEqual(argv[:8], [self.prefix, str(self.root / 'build/install-media'),
                                            '--prefix', self.prefix, '--lang', 'ja-JP',
                                            '--no-content', '--prepared-prefix'])
                options = argv[8:]
                for key, value in (('--from', '2'), ('--only', '2,4'), ('--app', 'inventor')):
                    if key in options:
                        self.assertEqual(options[options.index(key) + 1], value)
                    else:
                        self.assertIn(key + '=' + value, options)
                self.assertIn('--dry-run', options)
                self.assertIn('--redo', options)

    def test_rejects_fixed_unknown_and_positional_arguments(self):
        for args, label in (
            (('--prefix', '/other'), '--prefix'), (('--prefix=/other',), '--prefix'),
            (('--lang', 'en-US'), '--lang'), (('--lang=en-US',), '--lang'),
            (('--prepared-prefix',), '--prepared-prefix'),
            (('--prepared-prefix=false',), '--prepared-prefix'),
            (('--pref=/other',), '--pref'), (('/other/image',), 'IMAGE'),
            (('--', '/other/image'), '--'), (('--dry-run=true',), '--dry-run'),
            (('--with=ContentCenter',), '--with'), (('--no-content',), '--no-content'),
        ):
            with self.subTest(args=args):
                result = self.install(*args)
                self.assertEqual(result.returncode, 2)
                self.assertIn(label, result.stderr)
                self.assertEqual(result.stdout, '')

    def test_app_cannot_explicitly_enable_content_center(self):
        for args in (('--app', 'dclibrary'), ('--app=dclibrary',)):
            with self.subTest(args=args):
                result = self.install(*args)
                self.assertEqual(result.returncode, 2)
                self.assertIn('--app', result.stderr)
                self.assertIn('inventor', result.stderr)
                self.assertEqual(result.stdout, '')

    def test_value_option_does_not_consume_another_flag_as_its_value(self):
        for args in (('--only', '--lang=de-DE'), ('--from=',), ('--app',)):
            with self.subTest(args=args):
                result = self.install(*args)
                self.assertEqual(result.returncode, 2)
                self.assertIn(args[0].split('=')[0], result.stderr)
                self.assertEqual(result.stdout, '')
