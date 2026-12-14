import tempfile
import unittest
from pathlib import Path

from buildloop import parse_roadmap, load_state, save_state

ROADMAP = Path(__file__).parent / "roadmap.md"


class RoadmapStateTests(unittest.TestCase):
    def setUp(self):
        self._td = tempfile.TemporaryDirectory()
        self.addCleanup(self._td.cleanup)
        self.tmp = self._td.name

    def test_parse_roadmap_reads_all_entries(self):
        entries = parse_roadmap(ROADMAP.read_text())
        self.assertEqual([e.id for e in entries], ["server-admin-api", "rebrand", "macos-target",
            "desktop-library", "mac-reader", "inbox-server", "ship", "retire-macapp"])
        self.assertEqual(entries[0].repo, "gutter-server")
        self.assertEqual(entries[0].requires, ["rthaines211/gutter-server#15", "rthaines211/gutter-server#16"])
        self.assertEqual(entries[7].repo, "gutter-server")
        self.assertTrue(all(e.scope and e.done_when for e in entries))

    def test_state_roundtrip_and_default(self):
        p = Path(self.tmp) / "state.json"
        s = load_state(p)
        self.assertEqual(s["done"], [])
        self.assertEqual(s["splits"], {})
        save_state(p, {"entry": "rebrand", "step": "build", "attempts": 1, "pr": None, "handoff_at": None, "done": ["server-admin-api"]})
        s = load_state(p)
        self.assertEqual(s["step"], "build")
        self.assertEqual(s["splits"], {})
        self.assertFalse((Path(self.tmp) / "state.json.tmp").exists())


if __name__ == "__main__":
    unittest.main()
