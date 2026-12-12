"""Verify a frozen release plan against the candidate and retained evidence."""
import hashlib
import json
from pathlib import Path
import re
import subprocess


CHECKS = {"swiftlint", "fast", "diff", "code", "product", "coverage", "package"}
PRODUCT_KINDS = {"feature", "change", "fix"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def unique_fields(pairs):
    fields = {}
    for key, value in pairs:
        require(key not in fields, f"Duplicate field: {key}")
        fields[key] = value
    return fields


def read_json(path):
    data = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_fields)
    require(isinstance(data, dict), f"Expected an object in {path.name}")
    return data


def git(root, *args):
    return subprocess.check_output(["git", "-C", str(root), *args], text=True, stderr=subprocess.PIPE).strip()


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def required_text(record, field):
    value = record.get(field)
    require(isinstance(value, str) and value.strip(), f"Missing {field}")
    return value


def by_id(rows, label):
    require(isinstance(rows, list) and rows, f"Missing or empty {label}")
    result = {}
    for row in rows:
        require(isinstance(row, dict), f"Invalid {label} entry")
        key = required_text(row, "id")
        require(key not in result, f"Duplicate {label} ID: {key}")
        result[key] = row
    return result


def check_evidence(directory, entry, status="passed"):
    require(isinstance(entry, dict) and entry.get("status") == status, f"Expected result: {status}")
    required_text(entry, "observed")
    relative = Path(required_text(entry, "evidence"))
    path = (directory / relative).resolve()
    require(not relative.is_absolute() and directory.resolve() in path.parents, "Evidence outside release directory")
    require(path.is_file() and path.stat().st_size, f"Missing or empty evidence: {relative}")
    require(digest(path) == entry.get("sha256"), f"Evidence digest mismatch: {relative}")
    return path


def check_case(root, directory, source, changed, case, result):
    kind = required_text(case, "kind")
    require(kind in PRODUCT_KINDS | {"regression", "manual"}, f"Unknown kind: {kind}")
    for field in ("requirement", "action", "expected"):
        required_text(case, field)
    evidence = check_evidence(directory, result)
    if kind == "manual":
        required_text(case, "limitation")
        required_text(result, "observer")
        return
    test = required_text(case, "test")
    require(result.get("test") == test, "Executed test differs from the planned test")
    filename, _, symbol = test.partition("::")
    require(filename.startswith(("Tests/", "XCUITests/", "Sources/")) and symbol.strip()
            and ".." not in Path(filename).parts, "Expected a repository test path and symbol")
    require(filename.endswith((".swift", ".py")), "Expected an automated test source file")
    if filename.startswith("Sources/"):
        require("Smoke" in Path(filename).name, "Expected an in-app smoke test")
    if kind in PRODUCT_KINDS:
        require(filename in changed, f"Test file was not added or strengthened: {filename}")
    code = git(root, "show", f"{source}:{filename}")
    require(re.search(r"^\s*(?:(?:private|fileprivate|static|class|package|public|internal|async|@\w+)\s+)*"
                      r"(?:func|def)\s+" + re.escape(symbol) + r"\s*\(", code, re.MULTILINE),
            f"Test function absent from build source: {symbol}")
    require(symbol.encode() in evidence.read_bytes(), f"Execution evidence does not name {symbol}")
    require(type(result.get("executed")) is int and result["executed"] > 0, "No test executed")
    for field in ("failed", "skipped"):
        require(type(result.get(field)) is int and result[field] == 0, f"Invalid or nonzero {field} count")
    if kind == "fix":
        reproduction = result.get("reproduction")
        require(isinstance(reproduction, dict), "Missing defect reproduction")
        require(reproduction.get("test") == test, "Reproduction uses another test")
        baseline = check_evidence(directory, reproduction, status="reproduced")
        require(symbol.encode() in baseline.read_bytes(), f"Reproduction evidence does not name {symbol}")
        require(reproduction["sha256"] != result["sha256"], "Baseline and passing evidence are identical")


def check_candidate(root, report, assets):
    version, build = report["version"], report["build"]
    directory = root / "docs" / "images" / f"v{version}"
    audit = read_json(directory / "artifact-audit.json")
    source = required_text(audit, "buildSourceCommit")
    require(re.fullmatch("[a-f0-9]{40}", source), "Expected a full build commit")
    require(audit.get("status") == "passed" and audit.get("version") == version
            and audit.get("build") == build, "Mismatched or failed package audit")
    for field in ("archiveSignatureVerified", "feedSignatureVerified", "exactFeedBoundaryVerified",
                  "modifiedPayloadsRejected", "extractedBytesModesAndSymlinksMatch", "deepStrictCodesignPassed"):
        require(audit.get(field) is True, f"Missing package verification: {field}")
    for name, field in ((f"CountdownManager-{version}-{build}.zip", "archiveSHA256"), ("appcast.xml", "feedSHA256")):
        path = assets / name
        require(path.is_file() and path.stat().st_size and digest(path) == audit.get(field),
                f"Missing, empty or unaudited asset: {name}")

    plan_path = directory / "acceptance-plan.json"
    plan = read_json(plan_path)
    receipt = read_json(directory / "acceptance.json")
    require(receipt.get("buildSourceCommit") == source and receipt.get("planSHA256") == digest(plan_path)
            and receipt.get("auditSHA256") == digest(directory / "artifact-audit.json"), "Stale acceptance receipt")
    require(git(root, "branch", "--show-current") == "main", "Candidate must be on main")
    require(not git(root, "status", "--porcelain"), "Candidate checkout must be clean")
    git(root, "merge-base", "--is-ancestor", source, "HEAD")
    drift = git(root, "diff", "--name-only", source, "HEAD", "--", ".",
                ":(exclude)docs/images/**", ":(exclude)docs/releases/**", ":(exclude)README.md")
    require(not drift, "Build inputs changed after the audited source")
    relative = plan_path.relative_to(root).as_posix()
    require(git(root, "rev-parse", f"{source}:{relative}") == git(root, "hash-object", relative),
            "Plan differs from the one frozen with the build")
    previous = required_text(plan, "previousTag")
    require(re.fullmatch(r"v\d+\.\d+\.\d+", previous) and previous != f"v{version}", "Invalid previous tag")
    base = f"refs/tags/{previous}"
    git(root, "merge-base", "--is-ancestor", base, source)
    require(git(root, "describe", "--tags", "--abbrev=0", "--match", "v[0-9]*", source) == previous,
            "Previous tag does not match the release history")
    changed = set(git(root, "diff", "--name-only", "--no-renames", base, source).splitlines())
    cases = by_id(plan.get("cases"), "planned cases")
    results = by_id(receipt.get("results"), "results")
    require(results.keys() == cases.keys(),
            f"Missing results: {sorted(cases.keys() - results.keys())}, unexpected: {sorted(results.keys() - cases.keys())}")
    product = {key for key, case in cases.items() if required_text(case, "kind") in PRODUCT_KINDS}
    if not product:
        required_text(plan, "noBehaviourChangeReason")
    checks = receipt.get("checks")
    require(isinstance(checks, dict) and CHECKS <= checks.keys(), "Missing required checks or verdicts")
    for key, entry in checks.items():
        try:
            check_evidence(directory, entry)
        except ValueError as error:
            report["errors"].append(f"{key}: {error}")
    passed = 0
    for key, case in cases.items():
        try:
            if case.get("kind") == "manual":
                require(required_text(case, "automatedCase") in product, "Manual boundary needs an automated product case")
            check_case(root, directory, source, changed, case, results[key])
            passed += 1
        except ValueError as error:
            report["errors"].append(f"{key}: {error}")
    report["acceptance"] = {"source": source, "previousTag": previous, "passed": passed, "required": len(cases)}
