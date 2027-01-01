"""Exercise Windows output naming without downloading the SDK."""
import os
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from build import programs


class ProgramNameTests(unittest.TestCase):
    def select(self, filename, name=""):
        with TemporaryDirectory() as tmp:
            app = Path(tmp) / filename
            app.touch()
            with patch.dict(os.environ, WINDOWS_APP=str(app), WINDOWS_NAME=name):
                return programs()[0][0]

    def test_reserved_override(self):
        for name in ("con", "PrN", "aUx", "NUL", "COM1.editor", "com9", "Lpt1", "lpt9.a.b"):
            with self.subTest(name=name), self.assertRaisesRegex(SystemExit, "reserved"):
                self.select("main.goose", name)

    def test_reserved_source_stem(self):
        with self.assertRaisesRegex(SystemExit, "reserved"):
            self.select("NuL.notes.goose")
        self.assertEqual(self.select("NuL.notes.goose", "Notes"), "Notes")

    def test_non_device_names(self):
        for name in ("auxiliary", "COM10", "LPT12", "notes.con"):
            with self.subTest(name=name):
                self.assertEqual(self.select(name + ".goose"), name)
