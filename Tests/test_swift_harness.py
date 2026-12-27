"""Regression checks for hook state, gates and concurrency; no app data or Swift builds."""

import contextlib
from concurrent.futures import ThreadPoolExecutor
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
HARNESS_PATH = Path(os.environ.get(
    "SWIFT_HARNESS_PATH",
    str(Path(__file__).resolve().parents[1] / ".codex/hooks/swift_harness.py"),
))
spec = importlib.util.spec_from_file_location("swift_harness", HARNESS_PATH)
harness = importlib.util.module_from_spec(spec)
spec.loader.exec_module(harness)

# Independent expectations: omitting a verifier from the hook must break a regression.
VERIFICATION_INPUTS = (
    ".codex/hooks/swift_harness.py",
    ".swiftlint.yml",
    "verify.sh",
    "Package.resolved",
    "Resources/config.yaml",
    "Tests/test_native_design_system.py",
    "Tests/test_native_design_contract.py",
    "Tests/test_localization_resources.py",
    "Tests/test_countdown_archive.py",
    "scripts/check_countdown_archive.py",
    "CountdownManager.xcodeproj/project.pbxproj",
    "Sources/CountdownCore/Resources/ru.lproj/InfoPlist.strings",
    "Sources/CountdownCore/Resources/ru.lproj/Localizable.strings",
    "Sources/CountdownCore/Resources/en.lproj/InfoPlist.strings",
    "Sources/CountdownCore/Resources/en.lproj/Localizable.strings",
    "scripts/native_design_contract.py",
    "Resources/NativeDesignContract.json",
    "docs/qa/native-component-families-2026-10-28.json",
)


def worker(root, stage):
    root = Path(root)
    original_replace = Path.replace

    def slow_replace(path, target):
        # Widen the original shared-temporary-file race deterministically.
        time.sleep(0.03)
        return original_replace(path, target)

    with (
        patch.object(harness, "hook_paths", return_value=(root, root / "state.json")),
        patch.object(harness, "read_event", return_value={"session_id": "concurrent"}),
        patch.object(harness, "swift_snapshot", return_value={"Example.swift": "new"}),
        patch.object(harness, "lint_command", return_value=(0, "")),
        patch.object(harness, "run", return_value=subprocess.CompletedProcess([], 0, "")),
        patch.object(Path, "replace", slow_replace),
        patch.object(sys, "argv", [str(HARNESS_PATH), stage]),
    ):
        return harness.main()


def state_for(snapshot=None, *, touched=False, gate=None):
    snapshot = snapshot if snapshot is not None else {"Example.swift": "same"}
    return {"baseline": snapshot.copy(), "current": snapshot.copy(),
            "swift_touched": touched, "last_gate_pass": gate}


class SwiftHarnessChecks(unittest.TestCase):
    def test_hook_paths_respect_separate_git_directory_from_a_nested_cwd(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-paths-") as directory:
            base = Path(directory).resolve()
            for checkout_name, expected_calls in (("checkout with spaces", 1), ("checkout\nwrapped", 3)):
                with self.subTest(checkout_name=checkout_name):
                    root = base / checkout_name
                    git_directory = base / f"{checkout_name}.git"
                    subprocess.run(
                        ["git", "init", "--quiet", "--separate-git-dir", str(git_directory), str(root)],
                        check=True, capture_output=True,
                    )
                    nested = root / "Sources" / "CountdownCore"
                    nested.mkdir(parents=True)
                    with patch.object(harness, "run", wraps=harness.run) as git:
                        checkout, state = harness.hook_paths(nested, "existing-session")

                    token = hashlib.sha256(b"existing-session").hexdigest()
                    self.assertEqual(checkout, root)
                    self.assertEqual(state, git_directory / "codex-hook-state" / f"{token}.json")
                    self.assertTrue(state.parent.is_dir())
                    self.assertEqual(git.call_count, expected_calls)

    def test_parallel_lifecycle_calls_preserve_state(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            root = Path(directory)
            harness.save_state(root / "state.json", {
                "baseline": {"Example.swift": "old"},
                "current": {"Example.swift": "old"},
                "swift_touched": False,
                "last_gate_pass": None,
            })

            def launch(stage):
                return subprocess.run(
                    [sys.executable, str(Path(__file__).resolve()), "--worker", directory, stage],
                    capture_output=True, text=True, timeout=15,
                )

            stages = ["post-tool-use", "session-start", "stop"] * 8
            with ThreadPoolExecutor(max_workers=12) as pool:
                results = list(pool.map(launch, stages))
            for result in results:
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertNotIn('"decision": "block"', result.stdout, result.stdout)
            state = harness.load_state(root / "state.json")
            self.assertTrue(state["swift_touched"])
            self.assertEqual(state["baseline"], {"Example.swift": "old"})
            self.assertEqual(state["current"], {"Example.swift": "new"})
            self.assertFalse((root / "state.tmp").exists())

    def test_read_only_call_does_not_run_lint(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            root = Path(directory)
            path = root / "state.json"
            snapshot = {"Example.swift": "same"}
            harness.save_state(path, state_for(snapshot))
            with (
                patch.object(harness, "swift_snapshot", return_value=snapshot),
                patch.object(harness, "lint_command") as lint,
                patch.object(harness, "save_state") as save,
            ):
                harness.post_tool_use(root, {}, path)
            lint.assert_not_called()
            save.assert_not_called()
            self.assertFalse(harness.load_state(path)["swift_touched"])

    def test_swift_edit_still_blocks_on_lint_failure(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            root = Path(directory)
            path = root / "state.json"
            harness.save_state(path, state_for({"Example.swift": "old"}))
            output = io.StringIO()
            with (
                patch.object(harness, "swift_snapshot", return_value={"Example.swift": "new"}),
                patch.object(harness, "lint_command", return_value=(1, "lint rejected")) as lint,
                contextlib.redirect_stdout(output),
            ):
                harness.post_tool_use(root, {}, path)
            lint.assert_called_once_with(root, ["Example.swift"])
            self.assertEqual(json.loads(output.getvalue())["decision"], "block")
            self.assertTrue(harness.load_state(path)["swift_touched"])

    def test_state_read_errors_and_invalid_shapes_are_not_missing_state(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            path = Path(directory) / "state.json"
            self.assertIsNone(harness.load_state(path))
            invalid = ["{broken", "[]", json.dumps({}),
                       json.dumps({**state_for(), "current": []}),
                       json.dumps({**state_for(), "current": {"Example.swift": 42}}),
                       json.dumps({**state_for(), "swift_touched": "false"}),
                       json.dumps({**state_for(), "last_gate_pass": 42})]
            for value in invalid:
                with self.subTest(value=value):
                    path.write_text(value)
                    with self.assertRaises(RuntimeError):
                        harness.load_state(path)
                    self.assertEqual(path.read_text(), value)
            path.unlink()
            path.mkdir()
            with self.assertRaises(RuntimeError):
                harness.load_state(path)

    def test_corrupt_state_reports_failure_without_overwriting_or_looping(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            root = Path(directory)
            path = root / "state.json"
            path.write_text("{broken")
            with (
                patch.object(harness, "hook_paths", return_value=(root, path)),
                patch.object(harness, "read_event") as event,
                patch.object(harness, "swift_snapshot", return_value={"Example.swift": "new"}),
                patch.object(harness, "lint_command") as lint,
            ):
                for stage, active, expected_key in (
                    ("post-tool-use", False, "systemMessage"),
                    ("stop", False, "reason"),
                    ("stop", True, "systemMessage"),
                ):
                    with self.subTest(stage=stage, active=active):
                        event.return_value = {"session_id": "test", "stop_hook_active": active}
                        output = io.StringIO()
                        with (
                            patch.object(sys, "argv", [str(HARNESS_PATH), stage]),
                            contextlib.redirect_stdout(output),
                        ):
                            self.assertEqual(harness.main(), 0)
                        response = json.loads(output.getvalue())
                        self.assertIn("Cannot read Swift verification state", response[expected_key])
                        self.assertEqual(response.get("decision"), "block" if expected_key == "reason" else None)
            self.assertEqual(path.read_text(), "{broken")
            lint.assert_not_called()

    def test_missing_baseline_recovers_on_post_tool_and_requires_full_gate(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            root = Path(directory)
            path = root / "state.json"
            snapshot = {"Example.swift": "first edit already on disk"}
            output = io.StringIO()
            with (
                patch.object(harness, "swift_snapshot", return_value=snapshot) as snapshots,
                patch.object(harness, "lint_command", return_value=(0, "")) as lint,
                patch.object(harness, "run", return_value=subprocess.CompletedProcess([], 0, "")) as run,
                contextlib.redirect_stdout(output),
            ):
                harness.post_tool_use(root, {}, path)
                self.assertEqual(output.getvalue(), "")
                self.assertTrue(harness.load_state(path)["swift_touched"])
                lint.assert_not_called()
                run.assert_not_called()
                harness.session_start(root, {}, path)
                self.assertTrue(harness.load_state(path)["swift_touched"])
                snapshots.return_value = {"Example.swift": "second edit"}
                harness.post_tool_use(root, {}, path)
                lint.assert_called_once_with(root, ["Example.swift"])
                harness.stop(root, {}, path)
                lint.assert_called_with(root)
                run.assert_called_once_with([str(root / "verify.sh"), "fast"], cwd=root)

    def test_missing_baseline_at_stop_rechecks_after_failed_repair_and_caches_only_pass(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            root = Path(directory)
            path = root / "state.json"
            snapshot = {"Example.swift": "first edit already on disk"}
            with (
                patch.object(harness, "swift_snapshot", return_value=snapshot),
                patch.object(harness, "lint_command", return_value=(0, "")) as lint,
                patch.object(harness, "run", return_value=subprocess.CompletedProcess([], 1, "test failure")) as run,
            ):
                output = io.StringIO()
                with contextlib.redirect_stdout(output):
                    harness.stop(root, {"stop_hook_active": False}, path)
                self.assertEqual(json.loads(output.getvalue())["decision"], "block")
                self.assertIsNone(harness.load_state(path)["last_gate_pass"])

                output = io.StringIO()
                with contextlib.redirect_stdout(output):
                    harness.stop(root, {"stop_hook_active": True}, path)
                response = json.loads(output.getvalue())
                self.assertNotIn("decision", response)
                self.assertIn("test failure", response["systemMessage"])
                self.assertIsNone(harness.load_state(path)["last_gate_pass"])

                run.return_value = subprocess.CompletedProcess([], 0, "")
                with contextlib.redirect_stdout(io.StringIO()):
                    harness.stop(root, {}, path)
                    harness.stop(root, {}, path)
                self.assertEqual(lint.call_count, 3)
                self.assertEqual(run.call_count, 3)
                self.assertEqual(harness.load_state(path)["last_gate_pass"], harness.gate_fingerprint(root, snapshot))

    def test_session_start_then_read_only_needs_no_gates(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            root = Path(directory)
            path = root / "state.json"
            with (
                patch.object(harness, "swift_snapshot", return_value={"Example.swift": "same"}),
                patch.object(harness, "lint_command") as lint,
                patch.object(harness, "run") as run,
                contextlib.redirect_stdout(io.StringIO()),
            ):
                harness.session_start(root, {}, path)
                harness.post_tool_use(root, {}, path)
                harness.stop(root, {}, path)
            lint.assert_not_called()
            run.assert_not_called()
            self.assertFalse(harness.load_state(path)["swift_touched"])

    def test_full_lint_failure_blocks_and_never_runs_fast(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            root = Path(directory)
            path = root / "state.json"
            snapshot = {"Example.swift": "same"}
            harness.save_state(path, state_for(snapshot, touched=True))
            output = io.StringIO()
            with (
                patch.object(harness, "swift_snapshot", return_value=snapshot),
                patch.object(harness, "lint_command", return_value=(1, "lint failure")),
                patch.object(harness, "run") as run,
                contextlib.redirect_stdout(output),
            ):
                harness.stop(root, {}, path)
            self.assertEqual(json.loads(output.getvalue())["decision"], "block")
            self.assertIsNone(harness.load_state(path)["last_gate_pass"])
            run.assert_not_called()

    def test_fast_failure_blocks_and_does_not_cache_pass(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            root = Path(directory)
            path = root / "state.json"
            snapshot = {"Example.swift": "same"}
            harness.save_state(path, state_for(snapshot, touched=True))
            output = io.StringIO()
            with (
                patch.object(harness, "swift_snapshot", return_value=snapshot),
                patch.object(harness, "lint_command", return_value=(0, "")),
                patch.object(harness, "run", return_value=subprocess.CompletedProcess([], 1, "test failure")) as run,
                contextlib.redirect_stdout(output),
            ):
                harness.stop(root, {}, path)
            self.assertEqual(json.loads(output.getvalue())["decision"], "block")
            self.assertIsNone(harness.load_state(path)["last_gate_pass"])
            run.assert_called_once_with([str(root / "verify.sh"), "fast"], cwd=root)

    def test_pass_is_cached_then_new_swift_content_requires_recheck(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            root = Path(directory)
            path = root / "state.json"
            snapshot = {"Example.swift": "same"}
            harness.save_state(path, state_for(snapshot, touched=True))
            with (
                patch.object(harness, "swift_snapshot", return_value=snapshot) as snapshots,
                patch.object(harness, "lint_command", return_value=(0, "")) as lint,
                patch.object(harness, "run", return_value=subprocess.CompletedProcess([], 0, "PASS")) as run,
                contextlib.redirect_stdout(io.StringIO()),
            ):
                harness.stop(root, {}, path)
                self.assertEqual(harness.load_state(path)["last_gate_pass"], harness.gate_fingerprint(root, snapshot))
                harness.stop(root, {}, path)
                self.assertEqual(lint.call_count, 1)
                self.assertEqual(run.call_count, 1)
                snapshots.return_value = {"Example.swift": "new"}
                harness.stop(root, {}, path)
                self.assertEqual(lint.call_count, 2)
                self.assertEqual(run.call_count, 2)

    def test_verification_input_changes_invalidate_cached_pass(self):
        for filename in VERIFICATION_INPUTS:
            with self.subTest(filename=filename), tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
                root = Path(directory)
                config = root / filename
                config.parent.mkdir(parents=True, exist_ok=True)
                config.write_text("old")
                snapshot = {"Example.swift": "same"}
                path = root / "state.json"
                old_gate = harness.gate_fingerprint(root, snapshot)
                harness.save_state(path, state_for(snapshot, touched=True, gate=old_gate))
                config.write_text("new")
                with (
                    patch.object(harness, "swift_snapshot", return_value=snapshot),
                    patch.object(harness, "lint_command", return_value=(0, "")) as lint,
                    patch.object(harness, "run", return_value=subprocess.CompletedProcess([], 0, "PASS")) as run,
                    contextlib.redirect_stdout(io.StringIO()),
                ):
                    harness.stop(root, {}, path)
                lint.assert_called_once_with(root)
                run.assert_called_once_with([str(root / "verify.sh"), "fast"], cwd=root)
                self.assertNotEqual(harness.load_state(path)["last_gate_pass"], old_gate)
                with (
                    patch.object(harness, "swift_snapshot", return_value=snapshot),
                    patch.object(harness, "lint_command") as cached_lint,
                    patch.object(harness, "run") as cached_run,
                    contextlib.redirect_stdout(io.StringIO()),
                ):
                    harness.stop(root, {}, path)
                cached_lint.assert_not_called()
                cached_run.assert_not_called()

    def test_verification_input_creation_and_removal_change_fingerprint(self):
        for filename in VERIFICATION_INPUTS:
            with self.subTest(filename=filename), tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
                root = Path(directory)
                snapshot = {"Example.swift": "same"}
                missing = harness.gate_fingerprint(root, snapshot)
                dependency = root / filename
                dependency.parent.mkdir(parents=True, exist_ok=True)
                dependency.write_text("content")
                self.assertNotEqual(missing, harness.gate_fingerprint(root, snapshot))
                dependency.unlink()
                self.assertEqual(missing, harness.gate_fingerprint(root, snapshot))

    def test_changed_verifier_failure_blocks_then_retry_is_cached(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            root = Path(directory)
            dependency = root / "Tests/test_native_design_system.py"
            dependency.parent.mkdir()
            dependency.write_text("old verifier")
            snapshot = {"Example.swift": "same"}
            path = root / "state.json"
            old_gate = harness.gate_fingerprint(root, snapshot)
            harness.save_state(path, state_for(snapshot, touched=True, gate=old_gate))
            dependency.write_text("new verifier")
            output = io.StringIO()
            with (
                patch.object(harness, "swift_snapshot", return_value=snapshot),
                patch.object(harness, "lint_command", return_value=(0, "")) as lint,
                patch.object(harness, "run", return_value=subprocess.CompletedProcess([], 1, "changed verifier failed")) as run,
                contextlib.redirect_stdout(output),
            ):
                harness.stop(root, {}, path)
                self.assertEqual(json.loads(output.getvalue())["decision"], "block")
                self.assertNotEqual(harness.load_state(path)["last_gate_pass"], harness.gate_fingerprint(root, snapshot))
                run.return_value = subprocess.CompletedProcess([], 0, "PASS")
                harness.stop(root, {}, path)
                self.assertEqual(harness.load_state(path)["last_gate_pass"], harness.gate_fingerprint(root, snapshot))
                harness.stop(root, {}, path)
                self.assertEqual(lint.call_count, 2)
                self.assertEqual(run.call_count, 2)

    def test_readonly_and_prose_changes_preserve_a_valid_cache(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            root = Path(directory)
            snapshot = {"Example.swift": "same"}
            path = root / "state.json"
            gate = harness.gate_fingerprint(root, snapshot)
            harness.save_state(path, state_for(snapshot, touched=True, gate=gate))
            for filename in ("README.md", "DESIGN.md", "docs/PRODUCT.md"):
                prose = root / filename
                prose.parent.mkdir(parents=True, exist_ok=True)
                prose.write_text("Documentation-only change")
            with (
                patch.object(harness, "swift_snapshot", return_value=snapshot),
                patch.object(harness, "lint_command") as lint,
                patch.object(harness, "run") as run,
                contextlib.redirect_stdout(io.StringIO()),
            ):
                harness.post_tool_use(root, {}, path)
                harness.stop(root, {}, path)
            lint.assert_not_called()
            run.assert_not_called()
            self.assertEqual(harness.load_state(path)["last_gate_pass"], gate)

    def test_configuration_only_edit_requires_completion_gate_and_skips_incremental_swiftlint(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            root = Path(directory)
            path = root / "state.json"
            source = "Resources/config.yaml"
            initial = {source: "before"}
            current = {source: "after"}
            harness.save_state(path, state_for(initial, touched=False))
            success = subprocess.CompletedProcess([], 0, stdout="")
            with (
                patch.object(harness, "swift_snapshot", return_value=current),
                patch.object(harness, "lint_command", return_value=(0, "")) as lint,
                patch.object(harness, "run", return_value=success) as run,
                contextlib.redirect_stdout(io.StringIO()),
            ):
                harness.post_tool_use(root, {}, path)
                lint.assert_not_called()
                harness.stop(root, {}, path)
            lint.assert_called_once_with(root)
            run.assert_called_once_with([str(root / "verify.sh"), "fast"], cwd=root)

    def test_verifier_changes_without_swift_work_do_not_run_app_checks(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            root = Path(directory)
            path = root / "state.json"
            snapshot = {"Example.swift": "same"}
            with (
                patch.object(harness, "swift_snapshot", return_value=snapshot),
                patch.object(harness, "lint_command") as lint,
                patch.object(harness, "run") as run,
                contextlib.redirect_stdout(io.StringIO()),
            ):
                harness.session_start(root, {}, path)
                for filename in VERIFICATION_INPUTS:
                    dependency = root / filename
                    dependency.parent.mkdir(parents=True, exist_ok=True)
                    dependency.write_text("Changed verification input")
                harness.post_tool_use(root, {}, path)
                harness.stop(root, {}, path)
            lint.assert_not_called()
            run.assert_not_called()
            self.assertFalse(harness.load_state(path)["swift_touched"])

    def test_unreadable_verifier_blocks_instead_of_reusing_cached_pass(self):
        with tempfile.TemporaryDirectory(prefix="countdown-hook-check-") as directory:
            root = Path(directory)
            dependency = root / "Resources/NativeDesignContract.json"
            dependency.parent.mkdir()
            dependency.write_text("old contract")
            snapshot = {"Example.swift": "same"}
            path = root / "state.json"
            gate = harness.gate_fingerprint(root, snapshot)
            harness.save_state(path, state_for(snapshot, touched=True, gate=gate))
            dependency.unlink()
            dependency.mkdir()
            output = io.StringIO()
            with (
                patch.object(harness, "hook_paths", return_value=(root, path)),
                patch.object(harness, "read_event", return_value={"session_id": "test"}),
                patch.object(harness, "swift_snapshot", return_value=snapshot),
                patch.object(harness, "lint_command") as lint,
                patch.object(harness, "run") as run,
                patch.object(sys, "argv", [str(HARNESS_PATH), "stop"]),
                contextlib.redirect_stdout(output),
            ):
                harness.main()
            self.assertEqual(json.loads(output.getvalue())["decision"], "block")
            lint.assert_not_called()
            run.assert_not_called()


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--worker":
        raise SystemExit(worker(sys.argv[2], sys.argv[3]))
    unittest.main()
