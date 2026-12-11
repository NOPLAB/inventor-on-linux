# SPDX-License-Identifier: MIT
import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def scratch():
    directory = ROOT / '.work'
    directory.mkdir(exist_ok=True)
    return directory


def load_installer():
    source = ROOT / 'vendor/inventor-linux/scripts/install-from-image.py'
    spec = importlib.util.spec_from_file_location('image_installer', source)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module
