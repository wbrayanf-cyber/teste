"""Verify the Swift build double handles both app modules independently."""
from pathlib import Path
import os
import subprocess
import tempfile
import unittest

from test_build import FAKE_XCRUN

class SwiftMockTests(unittest.TestCase):
    def test_online_compiler_outputs_no_appintents_constants(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            xcrun = root / "xcrun"
            xcrun.write_text(FAKE_XCRUN)
            xcrun.chmod(0o755)
            for name in ("WQShortcuts.swift", "WQExternalOnline.swift"):
                (root / name).touch()
            env = dict(os.environ, FAKE_SDK=str(root))
            def run(*arguments):
                return subprocess.run([str(xcrun), "--sdk", "iphoneos", "swiftc", *arguments],
                                      cwd=root, env=env, capture_output=True, text=True)
            shortcuts = run("-module-name", "WQFiles", "-emit-const-values-path", "shortcuts.const",
                            "-c", "WQShortcuts.swift", "-o", "shortcuts.o")
            self.assertEqual(shortcuts.returncode, 0, shortcuts.stderr)
            self.assertTrue((root / "shortcuts.const").is_file())
            online = run("-module-name", "WQExternalOnline", "-c", "WQExternalOnline.swift", "-o", "online.o")
            self.assertEqual(online.returncode, 0, online.stderr)
            self.assertTrue((root / "online.o").is_file())
            missing_constants = run("-module-name", "WQFiles", "-c", "WQShortcuts.swift", "-o", "bad.o")
            self.assertNotEqual(missing_constants.returncode, 0)
            unexpected_constants = run("-module-name", "WQExternalOnline", "-emit-const-values-path",
                                       "bad.const", "-c", "WQExternalOnline.swift", "-o", "bad.o")
            self.assertNotEqual(unexpected_constants.returncode, 0)

if __name__ == "__main__":
    unittest.main()
