"""Static wiring checks; real picker permissions require a device."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]

class PatchAppsIntegrationTests(unittest.TestCase):
    def test_shared_import_and_app_menu(self):
        apps = (ROOT / 'WQApps.m').read_text()
        patches = (ROOT / 'WQPatches.m').read_text()
        store = (ROOT / 'WQPatchStore.m').read_text()
        self.assertIn('Import as Patch…', apps)
        self.assertIn('initCreatingPatchForAppName:app.name bundleID:app.bundleID', apps)
        self.assertIn('WQAppsCoordinatePickedImport(url, &coordinationError', apps)
        self.assertIn('WQAppsCoordinatePickedImport(source, &coordinationError', store)
        self.assertIn('wq_present_folder_picker(self, self, NO)', patches)
        self.assertIn('patchQueue(void) { return wq_io(); }', patches)
        self.assertNotIn('wq_grant(', patches + store)
        self.assertNotIn('wq_restore_backup(', patches + store)

    def test_shared_durable_write_and_original_backup(self):
        access = (ROOT / 'WQAccess.m').read_text()
        target = (ROOT / 'WQPatchTarget.m').read_text()
        store = (ROOT / 'WQPatchStore.m').read_text()
        for code in (access, target):
            self.assertIn('WQDurableWriteAll(', code)
            self.assertIn('WQDurableSync(', code)
        self.assertIn('patchWriteVerified(original, backup, inner)', store)
        self.assertIn('return matches(parent, name, false, replacement, replacementSize);', target)
        self.assertIn('return matches(parent, name, true, NULL, 0);', target)

if __name__ == '__main__':
    unittest.main()
