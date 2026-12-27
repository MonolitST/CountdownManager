#!/usr/bin/env python3
"""Codex hooks for incremental SwiftLint and Swift/YAML completion gates."""

from __future__ import annotations

import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from typing import Any


def run(
    command: list[str],
    *,
    cwd: Path,
    env: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        command,
        cwd=cwd,
        env=env,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        check=False,
    )


def read_event() -> dict[str, Any]:
    try:
        value = json.load(sys.stdin)
    except (json.JSONDecodeError, OSError):
        return {}
    return value if isinstance(value, dict) else {}


def swift_snapshot(root: Path) -> dict[str, str]:
    result = subprocess.run(
        ["git", "ls-files", "-co", "--exclude-standard", "-z", "--", "*.swift", "Resources/config.yaml"],
        cwd=root,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.decode(errors="replace").strip())

    snapshot: dict[str, str] = {}
    for raw_path in result.stdout.split(b"\0"):
        if not raw_path:
            continue
        relative_path = raw_path.decode(errors="surrogateescape")
        absolute_path = root / relative_path
        if absolute_path.is_file():
            snapshot[relative_path] = hashlib.sha256(absolute_path.read_bytes()).hexdigest()
    return snapshot


def changed_paths(before: dict[str, str], after: dict[str, str]) -> list[str]:
    paths = set(before) | set(after)
    return sorted(path for path in paths if before.get(path) != after.get(path))


def hook_paths(cwd: Path, session_id: str) -> tuple[Path, Path]:
    result = run(
        ["git", "rev-parse", "--path-format=absolute", "--show-toplevel",
         "--git-path", "codex-hook-state"],
        cwd=cwd,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stdout.strip() or "Cannot locate the Git checkout.")

    paths = result.stdout.splitlines()
    if len(paths) == 2 and all(Path(path).is_absolute() for path in paths):
        root, state_directory = map(Path, paths)
    else:
        # Git separates results with newlines, which may also occur in a path.
        root_result = run(["git", "rev-parse", "--show-toplevel"], cwd=cwd)
        if root_result.returncode != 0:
            raise RuntimeError(root_result.stdout.strip() or "Cannot locate the Git checkout.")
        root = Path(root_result.stdout.removesuffix("\n"))
        state_result = run(["git", "rev-parse", "--git-path", "codex-hook-state"], cwd=root)
        if state_result.returncode != 0:
            raise RuntimeError(state_result.stdout.strip() or "Cannot locate Git hook state.")
        state_directory = root / state_result.stdout.removesuffix("\n")

    state_directory.mkdir(parents=True, exist_ok=True)
    token = hashlib.sha256(session_id.encode()).hexdigest()
    return root.resolve(), state_directory / f"{token}.json"


def load_state(path: Path) -> dict[str, Any] | None:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return None
    except (json.JSONDecodeError, UnicodeError, OSError) as error:
        raise RuntimeError(f"Cannot read Swift verification state: {path}: {error}") from error
    if not isinstance(value, dict):
        raise RuntimeError(f"Invalid Swift verification state: {path}")
    for key in ("baseline", "current"):
        snapshot = value.get(key)
        if not isinstance(snapshot, dict) or not all(
            isinstance(name, str) and isinstance(checksum, str)
            for name, checksum in snapshot.items()
        ):
            raise RuntimeError(f"Invalid Swift verification state field: {key}")
    if not isinstance(value.get("swift_touched"), bool):
        raise RuntimeError("Invalid Swift verification state field: swift_touched")
    if value.get("last_gate_pass") is not None and not isinstance(value["last_gate_pass"], str):
        raise RuntimeError("Invalid Swift verification state field: last_gate_pass")
    return value


def save_state(path: Path, state: dict[str, Any]) -> None:
    temporary_path = path.with_suffix(".tmp")
    temporary_path.write_text(
        json.dumps(state, ensure_ascii=False, sort_keys=True), encoding="utf-8"
    )
    temporary_path.replace(path)


def swiftlint_path() -> str | None:
    discovered = shutil.which("swiftlint")
    if discovered:
        return discovered
    homebrew_path = Path("/opt/homebrew/bin/swiftlint")
    return str(homebrew_path) if homebrew_path.is_file() else None


def lint_command(root: Path, paths: list[str] | None = None) -> tuple[int, str]:
    executable = swiftlint_path()
    if executable is None:
        return (
            127,
            "SwiftLint is required. Install it with `brew install swiftlint` and retry.",
        )

    command = [
        executable,
        "lint",
        "--config",
        str(root / ".swiftlint.yml"),
        "--strict",
        "--no-cache",
        "--quiet",
    ]
    environment = os.environ.copy()
    if paths is not None:
        existing_paths = [path for path in paths if (root / path).is_file()]
        if not existing_paths:
            return 0, ""
        environment["SCRIPT_INPUT_FILE_COUNT"] = str(len(existing_paths))
        for index, path in enumerate(existing_paths):
            environment[f"SCRIPT_INPUT_FILE_{index}"] = str(root / path)
        command.append("--use-script-input-files")

    result = run(command, cwd=root, env=environment)
    return result.returncode, result.stdout.strip()


def snapshot_fingerprint(snapshot: dict[str, str]) -> str:
    payload = json.dumps(snapshot, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(payload.encode()).hexdigest()


def gate_fingerprint(root: Path, snapshot: dict[str, str]) -> str:
    inputs = {}
    # Keep the successful Swift gate tied to the verifiers it actually executes.
    # Prose docs stay outside this list; non-Swift sessions skip the gate in stop().
    for name in (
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
    ):
        try:
            inputs[name] = hashlib.sha256((root / name).read_bytes()).hexdigest()
        except FileNotFoundError:
            inputs[name] = None
    payload = json.dumps({"swift": snapshot, "verification": inputs}, sort_keys=True)
    return hashlib.sha256(payload.encode()).hexdigest()


def failure(reason: str, *, block: bool = True) -> None:
    reason = reason[-8000:]
    response = {"decision": "block", "reason": reason} if block else {"systemMessage": reason}
    print(json.dumps(response))


def initialize_state(path: Path, snapshot: dict[str, str], *, swift_touched: bool) -> dict[str, Any]:
    state = {
        "baseline": snapshot,
        "current": snapshot,
        "swift_touched": swift_touched,
        "last_gate_pass": None,
    }
    save_state(path, state)
    return state


def load_or_recover_state(path: Path, current: dict[str, str]) -> dict[str, Any]:
    state = load_state(path)
    if state is None:
        # With no startup snapshot, earlier Swift edits may already exist.
        return initialize_state(path, current, swift_touched=True)
    return state


def session_start(root: Path, event: dict[str, Any], path: Path) -> None:
    if load_state(path) is None:
        initialize_state(path, swift_snapshot(root), swift_touched=False)
    print("{}")


def post_tool_use(root: Path, event: dict[str, Any], path: Path) -> None:
    current = swift_snapshot(root)
    state = load_or_recover_state(path, current)

    changed = changed_paths(state["current"], current)
    state["current"] = current

    if not changed:
        return

    state["swift_touched"] = True
    state["last_gate_pass"] = None
    save_state(path, state)

    swift_files = [path for path in changed if path.endswith(".swift")]
    if not swift_files:
        return
    return_code, output = lint_command(root, swift_files)
    if return_code != 0:
        details = output or "SwiftLint failed without diagnostic output."
        failure(f"Quick SwiftLint failed after a Swift edit.\n{details}")


def stop(root: Path, event: dict[str, Any], path: Path) -> None:
    current = swift_snapshot(root)
    state = load_or_recover_state(path, current)
    if changed_paths(state["current"], current):
        state["current"] = current
        state["swift_touched"] = True
        state["last_gate_pass"] = None
        save_state(path, state)

    if not state.get("swift_touched"):
        print("{}")
        return

    fingerprint = gate_fingerprint(root, current)
    if state.get("last_gate_pass") == fingerprint:
        print("{}")
        return

    # Stop can request one repair pass. If that pass fails, report the failed
    # gate without starting another continuation or caching a successful run.
    block = event.get("stop_hook_active") is not True
    return_code, output = lint_command(root)
    if return_code != 0:
        details = output or "SwiftLint failed without diagnostic output."
        failure(f"Full SwiftLint gate failed.\n{details}", block=block)
        return

    verification = run([str(root / "verify.sh"), "fast"], cwd=root)
    if verification.returncode != 0:
        details = verification.stdout.strip() or "verify.sh failed without output."
        failure(f"Swift regression gate `./verify.sh fast` failed.\n{details}", block=block)
        return

    state["current"] = current
    state["last_gate_pass"] = fingerprint
    save_state(path, state)
    print("{}")


def main() -> int:
    if len(sys.argv) != 2 or sys.argv[1] not in {
        "session-start",
        "post-tool-use",
        "stop",
    }:
        print("Usage: swift_harness.py session-start|post-tool-use|stop", file=sys.stderr)
        return 64

    event = read_event()
    stage = sys.argv[1]
    try:
        session_id = str(event.get("session_id") or "unknown-session")
        root, path = hook_paths(Path.cwd(), session_id)

        # Serialize the complete read/modify/write cycle for this session.
        # Keep the lock file in place so waiting processes share the same inode.
        with path.with_suffix(".lock").open("a") as lock_file:
            fcntl.flock(lock_file, fcntl.LOCK_EX)
            if stage == "session-start":
                session_start(root, event, path)
            elif stage == "post-tool-use":
                post_tool_use(root, event, path)
            else:
                stop(root, event, path)
    except Exception as error:  # Hooks must return a useful gate failure, not a traceback.
        failure(
            f"Swift harness hook failed: {error}",
            block=stage == "stop" and event.get("stop_hook_active") is not True,
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
