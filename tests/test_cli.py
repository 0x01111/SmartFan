import runpy
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch


class SnapshotTests(unittest.TestCase):
    def test_cli_uses_fresh_snapshot_and_expires_it(self):
        cli = runpy.run_path(str(Path(__file__).resolve().parents[1] / "bin/smartfan"))
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "state.json"
            state = dict(timestamp=time.time(), mode="auto", warning="Recovering", fans=[], sensors={})
            render = cli["render_status"]
            with patch.dict(render.__globals__, STATE_PATH=path), \
                 patch("subprocess.check_output", return_value="{}") as read:
                cli["save_json"](path, state)
                self.assertIn("Recovering", render())
                read.assert_not_called()
                state["timestamp"] -= 20
                cli["save_json"](path, state)
                self.assertNotIn("Recovering", render())
                read.assert_called_once()

    def test_cli_writes_only_local_override(self):
        cli = runpy.run_path(str(Path(__file__).resolve().parents[1] / "bin/smartfan"))
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "config.json"
            main = cli["main"]
            with patch.dict(main.__globals__, CONFIG_PATH=path), \
                 patch("sys.argv", ["smartfan", "mode", "manual", "--rpm", "3220"]):
                self.assertEqual(main(), 0)
                self.assertEqual(cli["load_config"](path)["manual_rpm"], 3220)
                self.assertEqual(cli["load_config"](cli["DEFAULT"])["mode"], "balanced")
