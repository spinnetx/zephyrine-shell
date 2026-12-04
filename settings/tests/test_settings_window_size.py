"""Размер окна центра управления: SettingsWindow.qml читает и пишет его через services/Persist.qml."""
import os
import re
import unittest

from tests.test_hypr import REAL_ROOT


def read(*parts):
    with open(os.path.join(REAL_ROOT, "quickshell", *parts), encoding="utf-8") as f:
        return f.read()


class SettingsWindowSizeTests(unittest.TestCase):
    def setUp(self):
        self.win = read("settings", "SettingsWindow.qml")
        self.persist = read("services", "Persist.qml")

    def test_restores_size_before_show(self):
        # Размер берётся из Persist при создании: окно не «прыгает» после появления.
        self.assertRegex(self.win, r"implicitWidth:\s*restoredSize\(Persist\.settingsWidth")
        self.assertRegex(self.win, r"implicitHeight:\s*restoredSize\(Persist\.settingsHeight")
        self.assertIn("Math.min(saved > 0 ? saved : def, max)", self.win)
        self.assertIn("minimumSize: minSize", self.win)
        self.assertIn('Qt.size(860, 560)', self.win)

    def test_clamped_to_screen(self):
        self.assertIn('Quickshell.screens.map(s => s[prop])', self.win)

    def test_saves_debounced_and_on_destruction(self):
        self.assertIn("onWidthChanged: rememberSize()", self.win)
        self.assertIn("onHeightChanged: rememberSize()", self.win)
        timer = re.search(r"Timer \{\s*id: sizeSaveTimer\s*interval: (\d+)", self.win)
        self.assertIsNotNone(timer)
        self.assertEqual(int(timer.group(1)), 500)
        self.assertIn("Component.onDestruction: flushSize()", self.win)
        self.assertIn("Persist.saveSettingsSize(pendingWidth, pendingHeight)", self.win)

    def test_persist_stores_size_in_state_json(self):
        self.assertIn("property int settingsWidth: 0", self.persist)
        self.assertIn("property int settingsHeight: 0", self.persist)
        self.assertIn("property int settingsWidth: 0", self.persist.split("adapter: JsonAdapter")[1])
        self.assertIn("function saveSettingsSize(w, h)", self.persist)
        self.assertIn("adapter.settingsWidth = w;", self.persist)
        self.assertIn("root.settingsWidth = adapter.settingsWidth;", self.persist)
        self.assertIn("view.writeAdapter();", self.persist.split("function saveSettingsSize")[1])

    def test_default_size(self):
        self.assertIn("readonly property int defaultWidth: 1040", self.win)
        self.assertIn("readonly property int defaultHeight: 700", self.win)


if __name__ == "__main__":
    unittest.main()
