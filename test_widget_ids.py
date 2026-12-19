"""Run from the checkout root with python -m unittest discover."""
import unittest
from pathlib import Path

from lupa.lua54 import LuaError, LuaRuntime


class OverlayTests(unittest.TestCase):
    def run_overlay(self, regression=False):
        lua = LuaRuntime()
        lua.globals().regression = regression
        lua.execute(Path('tests/widget_ids.lua').read_bytes(), name='@tests/widget_ids.lua')

    def test_widget_ids(self):
        self.run_overlay()

    def test_detects_original_harmony_conflict(self):
        with self.assertRaisesRegex(LuaError, 'duplicate ID.*Harmony'):
            self.run_overlay(regression=True)
