import io
import unittest
from contextlib import redirect_stdout
from unittest.mock import patch

from scripts.thermal_report import sample, report, window_cpu


class ThermalReportTests(unittest.TestCase):
    def test_fresh_only(self):
        state = dict(timestamp=20, summary=dict(cpu_max=55))
        for now, previous in [(31, 0), (19, 0), (21, 20)]:
            self.assertIsNone(sample(state, now, previous))
        self.assertIsNone(sample({}, 20, 0))

    def test_partial_metrics_and_privacy(self):
        state = dict(timestamp=20, summary=dict(cpu_max=55, ssd=None),
                     config_path="private", fans=[dict(id=1, actual=2200)])
        _, first = sample(state, 21, 0)
        _, second = sample(dict(timestamp=23, summary=dict(cpu_max=60)), 24, 20)
        out = io.StringIO()
        with redirect_stdout(out):
            report([first, second], 3)
        self.assertIn("2/3", out.getvalue())
        self.assertIn("2 | 57.5 | 60.0", out.getvalue())
        self.assertIn("Fan 1 (RPM) | 1", out.getvalue())
        for key in ("private", "SSD", "Fan 0"):
            self.assertNotIn(key, out.getvalue())

    @patch("scripts.thermal_report.subprocess.check_output", return_value="22 Other\n  9.5 WindowServer  ")
    def test_process_filter(self, _):
        self.assertEqual(window_cpu(), 9.5)
