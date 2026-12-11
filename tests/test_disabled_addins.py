# SPDX-License-Identifier: MIT
import os
from pathlib import Path
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from tests import ROOT, load_installer, scratch


SHARED_VIEWS = 'Addins/Autodesk.SharedViews.Inventor.addin'
TUTORIAL = 'Addins/Autodesk.InteractiveTutorial.Inventor.addin'
TUTORIAL_DLL = 'InteractiveTutorial.dll'
EN_RESOURCES = 'en-US/InteractiveTutorial.resources.dll'
JA_RESOURCES = 'ja-JP/InteractiveTutorial.resources.dll'


class DisabledAddins(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory(dir=scratch())
        self.addCleanup(work.cleanup)
        self.prefix = Path(work.name)
        self.installer = load_installer().Installer(SimpleNamespace(
            image=self.prefix / 'image', prefix=self.prefix, lang='ja-JP', dry_run=False))
        self.installer.logdir = str(self.prefix / 'logs')
        self.bin = self.prefix / 'drive_c/Program Files/Autodesk/Inventor 2027/Bin'
        self.disabled = self.bin / 'Addins-disabled'
        self.write(self.bin / 'Inventor.exe', 'placeholder')
        self.env = dict(os.environ, INVENTOR_PREFIX=str(self.prefix),
                        INVENTOR_CONFIG=str(self.prefix / 'no-config'))
        self.env.pop('INV_YEAR', None)

    @staticmethod
    def write(path, content):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)

    def disable(self):
        result = subprocess.run(['bash', str(ROOT / 'scripts/disable-sharedviews.sh')],
                                env=self.env, capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, 0, result.stderr)

    def restore(self):
        with patch.dict(os.environ, self.env, clear=True), patch('builtins.print'):
            self.installer.restore_originals()

    def test_round_trip_restores_all_components_including_ja_jp(self):
        files = (SHARED_VIEWS, TUTORIAL, TUTORIAL_DLL, EN_RESOURCES, JA_RESOURCES)
        for relative in files:
            self.write(self.bin / relative, relative)
        self.disable()
        for relative in files:
            self.assertFalse((self.bin / relative).exists())
        self.restore()
        for relative in files:
            self.assertEqual((self.bin / relative).read_text(), relative)
        self.assertFalse(any(path.is_file() for path in self.disabled.rglob('*')))

    def test_restore_keeps_both_files_on_collision_and_logs_it(self):
        source = self.disabled / JA_RESOURCES
        dest = self.bin / JA_RESOURCES
        self.write(source, 'old')
        self.write(dest, 'new')
        self.restore()
        self.assertEqual(dest.read_text(), 'new')
        self.assertEqual(source.read_text(), 'old')
        log = Path(self.installer.logdir, 'install.log').read_text()
        self.assertIn('already exists', log)
        self.assertIn('ja-JP', log)

    def test_upstream_layout_also_avoids_overwriting(self):
        legacy = self.bin.parent / 'Addins.disabled'
        kept = legacy / 'legacy.addin'
        self.write(kept, 'old add-in')
        self.write(self.bin / 'Addins/legacy.addin', 'new add-in')
        self.write(legacy / 'libs/InteractiveTutorial.resources.dll', 'legacy resources')
        self.restore()
        self.assertEqual((self.bin / 'Addins/legacy.addin').read_text(), 'new add-in')
        self.assertEqual(kept.read_text(), 'old add-in')
        self.assertEqual((self.bin / EN_RESOURCES).read_text(), 'legacy resources')

    def test_disable_deduplicates_recreated_files_and_is_idempotent(self):
        source = self.bin / SHARED_VIEWS
        self.write(source, 'unchanged')
        self.disable()
        self.write(source, 'unchanged')
        self.disable()
        self.disable()
        self.assertFalse(source.exists())
        backups = [path for path in self.disabled.rglob('*') if path.is_file()]
        self.assertEqual([path.read_text() for path in backups], ['unchanged'])

    def test_disable_saves_previous_version_and_keeps_processing(self):
        source = self.bin / TUTORIAL_DLL
        self.write(source, 'old dll')
        self.disable()
        self.write(source, 'new dll')
        self.write(self.bin / JA_RESOURCES, 'new resources')
        self.disable()
        self.assertFalse(source.exists())
        self.assertFalse((self.bin / JA_RESOURCES).exists())
        self.assertEqual((self.disabled / TUTORIAL_DLL).read_text(), 'new dll')
        archives = list(self.disabled.glob(TUTORIAL_DLL + '.*'))
        self.assertEqual(len(archives), 1)
        self.assertRegex(archives[0].name, r'\.\d{8}T\d{6}Z\.')
        self.assertEqual(archives[0].read_text(), 'old dll')
        self.restore()
        self.assertEqual(source.read_text(), 'new dll')
        self.assertEqual((self.bin / JA_RESOURCES).read_text(), 'new resources')
        self.assertEqual(archives[0].read_text(), 'old dll')
