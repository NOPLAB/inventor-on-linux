# SPDX-License-Identifier: MIT
import fcntl
import json
import multiprocessing
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from tests import ROOT, load_installer, scratch


def write_state(prefix, ready):
    installer = load_installer().Installer(SimpleNamespace(
        image=prefix / 'image', prefix=prefix, lang='ja-JP', dry_run=False))
    ready.set()
    installer.mark_done('child')


class InstallerState(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory(dir=scratch())
        self.addCleanup(work.cleanup)
        self.prefix = Path(work.name)
        self.module = load_installer()
        self.installer = self.module.Installer(SimpleNamespace(
            image=self.prefix / 'image', prefix=self.prefix, lang='ja-JP', dry_run=False))
        self.state_file = Path(self.installer.state_file)

    def test_missing_state_is_empty(self):
        self.assertEqual(self.installer.state(), {})

    def test_corrupt_state_is_not_overwritten(self):
        for contents in (b'{"unfinished":', b'[]', b'\xff'):
            with self.subTest(contents=contents):
                self.state_file.write_bytes(contents)
                with self.assertRaisesRegex(RuntimeError, 'Restore.*backup'):
                    self.installer.mark_done('new')
                self.assertEqual(self.state_file.read_bytes(), contents)

    def test_licensing_repair_shares_state_handling(self):
        state_dir = self.prefix / 'state'
        manifest = state_dir / 'build/install-media/manifest'
        manifest.mkdir(parents=True)
        ns = self.module.odis.NS['m']
        (manifest / 'app.inventor.xml').write_text(
            f'<Application xmlns="{ns}"><Package name="AdskLicensing" '
            'path="manifest/pkg.licensing.xml"/></Application>')
        (manifest / 'pkg.licensing.xml').write_text(
            f'<Package xmlns="{ns}"><Configuration><InstallFile type="EXE" '
            'file="licensing.exe"/></Configuration></Package>')
        temp = self.prefix / 'drive_c/users/fixture/AppData/Local/Temp'
        temp.mkdir(parents=True)
        (temp / 'installbuilder_installer.log').write_text('LIC-INST-ERROR-69009748 error code 1053')
        base = self.prefix / 'drive_c/Program Files (x86)/Common Files/Autodesk Shared/AdskLicensing'
        exe = base / '1.2.3/AdskLicensingService/AdskLicensingService.exe'
        exe.parent.mkdir(parents=True)
        exe.touch()
        env = dict(os.environ, INVENTOR_PREFIX=str(self.prefix), INVENTOR_STATE_DIR=str(state_dir))
        env.pop('INV_NORMALIZE_REPARSE', None)
        command = [sys.executable, str(ROOT / 'scripts/repair-licensing-install.py')]

        self.state_file.write_text('{broken')
        failure = subprocess.run(command, env=env, capture_output=True, text=True, check=False)
        self.assertNotEqual(failure.returncode, 0)
        self.assertIn('Restore', failure.stderr)
        self.assertEqual(self.state_file.read_text(), '{broken')
        self.assertFalse((base / 'version.ini').exists())

        self.state_file.write_text('{"previous": "complete"}')
        success = subprocess.run(command, env=env, capture_output=True, text=True, check=False)
        self.assertEqual(success.returncode, 0, success.stderr)
        self.assertEqual(set(self.installer.state()), {'previous', 'manifest/pkg.licensing.xml'})
        self.assertTrue((base / 'version.ini').is_file())

    def test_update_replaces_state_file(self):
        self.installer.mark_done('old')
        with self.state_file.open() as old_file:
            self.installer.mark_done('new')
            self.assertNotEqual(os.fstat(old_file.fileno()).st_ino, self.state_file.stat().st_ino)
            self.assertEqual(set(json.load(old_file)), {'old'})
        self.assertEqual(set(self.installer.state()), {'old', 'new'})

    def test_failed_fsync_leaves_old_state_and_cleans_up_temp_file(self):
        self.installer.mark_done('old')
        with patch.object(self.module.os, 'fsync', side_effect=OSError('write failed')):
            with self.assertRaisesRegex(OSError, 'write failed'):
                self.installer.mark_done('new')
        self.assertEqual(set(self.installer.state()), {'old'})
        self.assertEqual(list(self.prefix.glob('*.tmp-*')), [])

    def test_writer_waits_for_state_lock(self):
        self.installer.mark_done('parent')
        ctx = multiprocessing.get_context('spawn')
        ready = ctx.Event()
        child = ctx.Process(target=write_state, args=(self.prefix, ready))
        with Path(str(self.state_file) + '.lock').open('a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            child.start()
            try:
                self.assertTrue(ready.wait(10), 'child did not start')
                child.join(timeout=0.5)
                self.assertTrue(child.is_alive(), 'child did not wait for the lock')
                self.assertEqual(set(self.installer.state()), {'parent'})
            finally:
                fcntl.flock(lock, fcntl.LOCK_UN)
                child.join(timeout=10)
                if child.is_alive():
                    child.terminate()
                    child.join()
        self.assertEqual(child.exitcode, 0)
        self.assertEqual(set(self.installer.state()), {'parent', 'child'})
