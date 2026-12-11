# SPDX-License-Identifier: MIT
import os
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from tests import load_installer, scratch


class InstallerExitCodes(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory(dir=scratch())
        self.addCleanup(work.cleanup)
        root = Path(work.name)
        self.inst = load_installer().Installer(SimpleNamespace(
            image=root / 'image', prefix=root / 'prefix', lang='ja-JP', dry_run=False))
        self.inst.logdir = str(root / 'logs')
        wine = root / 'wine'
        wine.write_text(r'''#!/usr/bin/env python3
import os
from pathlib import Path
import sys

if sys.argv[1:4] == ['cmd', '/d', '/c']:
    batch = Path(os.environ['WINEPREFIX'], 'drive_c', *sys.argv[4][3:].split('\\'))
    assert '%ERRORLEVEL%' in batch.read_text()
    assert 'exit /b %INV_ODIS_INSTALLER_RC%' in batch.read_text()
    if 'FAKE_WINDOWS_RC' in os.environ:
        (batch.parent / 'status.txt').write_text(os.environ['FAKE_WINDOWS_RC'] + '\r\n')
sys.exit(int(os.environ['FAKE_LINUX_RC']))
''')
        wine.chmod(0o700)
        self.inst.env['PATH'] = str(root) + os.pathsep + os.environ['PATH']

    def set_codes(self, windows, linux):
        self.inst.env.pop('FAKE_WINDOWS_RC', None)
        if windows is not None:
            self.inst.env['FAKE_WINDOWS_RC'] = str(windows)
        self.inst.env['FAKE_LINUX_RC'] = str(linux)

    def install(self, kind, windows, linux):
        self.set_codes(windows, linux)
        step = dict(name='Product', file='Product.' + kind, params='', msiProperties={})
        with patch('builtins.print'):
            return getattr(self.inst, 'do_' + kind)(step, 'step.log')

    def test_fatal_msi_reports_full_code(self):
        self.assertFalse(self.install('msi', 1603, 67))
        log = Path(self.inst.logdir, 'install.log').read_text()
        self.assertIn('exit code 1603 (fatal error', log)

    def test_reboot_required_is_success(self):
        for kind in ('msi', 'msp', 'exe'):
            with self.subTest(kind=kind):
                self.assertTrue(self.install(kind, 3010, 194))

    def test_nonzero_windows_code_with_zero_low_byte_fails(self):
        self.assertFalse(self.install('exe', 0x100, 0))

    def test_missing_record_fails_even_if_wine_exits_zero(self):
        self.assertFalse(self.install('msp', None, 0))

    def test_invalid_or_inconsistent_record_fails(self):
        for windows, linux in (('0 garbage', 0), ('4294967296', 0), (3010, 0)):
            with self.subTest(windows=windows):
                self.assertFalse(self.install('exe', windows, linux))

    def test_zero_and_restart_initiated_are_success(self):
        self.assertTrue(self.install('exe', 0, 0))
        self.assertTrue(self.install('exe', 1641, 105))
