"""Portable checks for the External UI integration (not a UIKit/device test)."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class ExternalIntegrationTests(unittest.TestCase):
    def test_dashboard_sources_in_all_build_routes(self):
        for filename in ("build.sh", "tests/run_all_tests.sh", "tests/run_scan_ui_tests.sh"):
            source = (ROOT / filename).read_text()
            for module in ("WQExternalStore.m", "WQExternalDashboard.m", "WQExternalLogin.m"):
                self.assertIn(module, source, filename)

    def test_launch_and_original_browser_are_both_connected(self):
        main = (ROOT / "main.m").read_text()
        self.assertIn("window.rootViewController = wq_make_external_dashboard(window);", main)
        self.assertIn("strongWindow.rootViewController = wq_make_root_view_controller();", main)
        self.assertIn("WQExternalOnlineService().authorized", main)
        self.assertIn("WQExternalLogin *login", main)
        self.assertEqual(main.count("openExternalDashboard { wq_show_external_dashboard(self); }"), 2)

    def test_store_and_icon_present(self):
        store = (ROOT / "WQExternalStore.m").read_text()
        for name in ("FF Normal", "FF MAX", "Texturas", "Hologramas", "Outros"):
            self.assertIn(f'@"{name}"', store)
        self.assertIn('@"Ativos" : @"Disponiveis"', store)
        self.assertIn("moveItemAtURL:source toURL:destination", store)
        self.assertTrue((ROOT / "icons/ExternalFileIcon.png").read_bytes().startswith(b"\x89PNG\r\n\x1a\n"))

if __name__ == "__main__":
    unittest.main()
