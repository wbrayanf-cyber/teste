"""Portable source wiring checks. These are not live-API or device tests."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
SWIFT = (ROOT / "WQExternalOnline.swift").read_text()
MAIN = (ROOT / "main.m").read_text()


class OnlineIntegrationTests(unittest.TestCase):
    def test_server_contract_is_the_supplied_contract(self):
        for value in ("https://teus7x-api.teus7x.workers.dev/validate",
                      "https://arquivos-api.teus7x.workers.dev/3105",
                      "wss://sync-3105.teus7x.workers.dev/ws",
                      "x-license-key", "x-device-id", "x-sync-session",
                      "cacheProtectionKey", "syncSessionTag", "confirmarVazio"):
            self.assertIn(value, SWIFT)
        self.assertIn("UIDevice.current.identifierForVendor", SWIFT)
        self.assertIn("kSecAttrAccessibleWhenUnlockedThisDeviceOnly", SWIFT)
        self.assertIn("AES.GCM.seal", SWIFT)
        self.assertIn("AES.GCM.open", SWIFT)

    def test_event_catalog_flow_and_fail_closed(self):
        for event in ("sync_ready", "catalog_changed", "license_changed", "stats_updated"):
            self.assertIn(f'case "{event}"', SWIFT)
        self.assertIn('clearSession(message: "Chave expirada."', SWIFT)
        self.assertIn('if !force, let remoteVersion', SWIFT)
        self.assertIn('hashBytes(cached) == expectedHash', SWIFT)
        self.assertIn('try OnlineDisk.write(JSONEncoder().encode(updated)', SWIFT)
        self.assertIn('licenseSubscribed', SWIFT)

    def test_scope_and_receipt(self):
        self.assertIn('appendingPathComponent("Projetos locais"', SWIFT)
        self.assertIn('values.isSymbolicLink != true', SWIFT)
        self.assertIn('completed: false', SWIFT)
        self.assertIn('completed: true', SWIFT)
        self.assertIn('current == record.before || current == record.after', SWIFT)
        self.assertNotIn('DevicePatchService', SWIFT)
        self.assertNotIn('/private/var/mobile/Containers', SWIFT)
        self.assertIn('if (!WQExternalOnlineService().authorized)', MAIN)

    def test_compiler_and_bridge(self):
        self.assertIn('WQExternalOnline.swift -o "$ONLINE_OBJECT"', (ROOT / "build.sh").read_text())
        self.assertIn('WQExternalOnline.swift -o "$OUT/WQExternalOnline.o"', (ROOT / "tests/run_all_tests.sh").read_text())
        bridge = (ROOT / "WQExternalOnlineBridge.h").read_text()
        self.assertIn('NSClassFromString(@"WQExternalOnline")', bridge)
        self.assertIn('@objc(loginWithKey:completion:)', SWIFT)
        self.assertIn('@objc(togglePackage:password:completion:)', SWIFT)

if __name__ == "__main__":
    unittest.main()
