"""Exercise the CountdownCore import rule through the real SwiftLint hook entry point."""

from pathlib import Path
import runpy
import shutil
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
lint_command = runpy.run_path(str(ROOT / ".codex/hooks/swift_harness.py"))["lint_command"]
CORE_FILE = "Sources/CountdownCore/Nested/Fixture.swift"
UI_FILE = "Sources/CountdownManager/Fixture.swift"
RULE = "countdown_core_ui_import"


class CoreImportBoundaryChecks(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="countdown-core-lint-")
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        shutil.copy2(ROOT / ".swiftlint.yml", self.root / ".swiftlint.yml")

    def write_fixture(self, path, source):
        fixture = self.root / path
        fixture.parent.mkdir(parents=True, exist_ok=True)
        fixture.write_text(source, encoding="utf-8")

    def test_core_ui_imports_fail_full_lint(self):
        for source in (
            "import AppKit\n",
            "import Cocoa\n",
            "import SwiftUI\n",
            "import class AppKit.NSView\n",
            "#if canImport(SwiftUI)\n@preconcurrency import SwiftUI\n#endif\n",
        ):
            with self.subTest(source=source):
                self.write_fixture(CORE_FILE, source)
                status, output = lint_command(self.root)
                self.assertNotEqual(status, 0, output)
                self.assertIn(f"/{CORE_FILE}:", output)
                self.assertIn(f"({RULE})", output)
                self.assertIn("CountdownManagerUI", output)

    def test_core_ui_import_fails_changed_file_lint(self):
        self.write_fixture(CORE_FILE, "import AppKit\n")
        status, output = lint_command(self.root, [CORE_FILE])
        self.assertNotEqual(status, 0, output)
        self.assertIn(f"/{CORE_FILE}:", output)
        self.assertIn(f"({RULE})", output)

    def test_allowed_imports_and_text_pass(self):
        self.write_fixture(
            CORE_FILE,
            'import Foundation\n'
            '/*\nimport AppKit\n*/\n'
            'let example = """\nimport SwiftUI\n"""\n',
        )
        self.write_fixture(UI_FILE, "import AppKit\nimport Cocoa\nimport SwiftUI\n")
        status, output = lint_command(self.root)
        self.assertEqual(status, 0, output)


if __name__ == "__main__":
    unittest.main()
