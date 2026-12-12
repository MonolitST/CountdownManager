import hashlib
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import acceptance
import check_release


class ReleaseChecks(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix='countdown-release-check-')
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        subprocess.run(['git', 'init', '--quiet', str(self.root)], check=True)
        self.write('Resources/Info.plist', plistlib.dumps({'CFBundleShortVersionString': '9.2.1', 'CFBundleVersion': '42'}))
        self.write('Sources/CountdownManager/WhatsNew.swift', 'static let releaseID = "9.2.1"')
        self.write('docs/images/v9.2.1/current.png', b'image-fixture')
        self.readme = '# Project\n\n9.2.1\n<img src="docs/images/v9.2.1/current.png">\n'
        self.write('README.md', self.readme)

    def write(self, name, content):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content if isinstance(content, bytes) else content.encode())

    def test_current_fixture_and_code_examples(self):
        self.write('README.md', self.readme + '\n```sh\n[not a doc link](not-installed.md)\n```\n')
        self.assertEqual(check_release.local_check(self.root)['errors'], [])

    def test_old_homepage_image_is_rejected_even_when_present(self):
        self.write('docs/images/v9.1.0/old.png', b'old')
        self.write('README.md', self.readme.replace('v9.2.1/current.png', 'v9.1.0/old.png'))
        self.assertTrue(any('not from v9.2.1' in error for error in check_release.local_check(self.root)['errors']))

    def test_native_release_help_mismatch_is_rejected(self):
        self.write('Sources/CountdownManager/WhatsNew.swift', 'static let releaseID = "9.1.0"')
        self.assertTrue(any('release-help ID' in error for error in check_release.local_check(self.root)['errors']))

    def test_broken_local_reference_is_rejected(self):
        self.write('README.md', self.readme + '\n[missing](docs/missing.md)\n')
        self.assertTrue(any('docs/missing.md' in error for error in check_release.local_check(self.root)['errors']))

    def public_downloads(self):
        archive, feed = b'archive', b'feed'
        self.write('docs/images/v9.2.1/artifact-audit.json', json.dumps({
            'archiveSHA256': hashlib.sha256(archive).hexdigest(),
            'feedSHA256': hashlib.sha256(feed).hexdigest()}))
        base = 'https://github.com/MonolitST/CountdownManager'
        stable = '/releases/latest/download/appcast.xml'
        versioned = '/releases/download/v9.2.1/'
        archive_path = versioned + 'CountdownManager-9.2.1-42.zip'
        return {
            base + '/releases/latest': (200, base + '/releases/tag/v9.2.1', b'latest'),
            base + archive_path: (200, '', archive),
            base + versioned + 'appcast.xml': (200, '', feed),
            base + stable: (200, '', feed),
            'https://raw.githubusercontent.com/MonolitST/CountdownManager/HEAD/README.md':
                (200, '', self.readme.encode()),
        }

    def run_public_check(self, downloads):
        report = check_release.local_check(self.root)
        with patch.object(check_release, 'download', side_effect=downloads.__getitem__):
            check_release.public_check(self.root, report)
        return report

    def test_organization_release_and_assets_are_checked(self):
        report = self.run_public_check(self.public_downloads())
        self.assertEqual(report['errors'], [])
        self.assertEqual(set(report['publicChecks']), {'latest', 'archive', 'versionFeed', 'stableFeed'})

    def test_wrong_default_branch_readme_is_rejected(self):
        downloads = self.public_downloads()
        downloads['https://raw.githubusercontent.com/MonolitST/CountdownManager/HEAD/README.md'] = (
            200, '', b'stale homepage')
        self.assertEqual(self.run_public_check(downloads)['errors'], [
            'GitHub default-branch README differs from local current README',
        ])


class CandidateAcceptance(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="countdown-acceptance-")
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name) / "repo"
        self.root.mkdir()
        self.git("init", "-q", "-b", "main")
        self.git("commit", "--allow-empty", "-qm", "Previous")
        self.assets = self.root.parent / "assets"
        self.assets.mkdir()
        self.directory = self.root / "docs/images/v9.2.1"
        self.directory.mkdir(parents=True)
        self.test = "Tests/Checks.swift::testSave"
        self.case = {"id": "save", "kind": "feature", "test": self.test,
                     "requirement": "Save", "action": "Save and reopen", "expected": "Value restored"}
        self.plan = {"previousTag": "v9.2.0", "cases": [self.case]}
        self.report = {"version": "9.2.1", "build": "42", "errors": []}
        self.receipt = {
            "results": [dict(self.proof("run.txt", "testSave passed"), id="save", test=self.test,
                             executed=1, failed=0, skipped=0)],
            "checks": {name: self.proof(name + ".txt", name + " accepted") for name in acceptance.CHECKS},
        }
        self.source = self.root / "Tests/Checks.swift"
        self.source.parent.mkdir()
        self.source.write_text("func testSave() throws { precondition(reopen() == saved) }")
        self.audit = {"status": "passed", "version": "9.2.1", "build": "42"}
        for field in ("archiveSignatureVerified", "feedSignatureVerified", "exactFeedBoundaryVerified",
                      "modifiedPayloadsRejected", "extractedBytesModesAndSymlinksMatch", "deepStrictCodesignPassed"):
            self.audit[field] = True
        for name, field in (("CountdownManager-9.2.1-42.zip", "archiveSHA256"), ("appcast.xml", "feedSHA256")):
            (self.assets / name).write_text(name)
            self.audit[field] = acceptance.digest(self.assets / name)

    def git(self, *args):
        return subprocess.check_output(["git", "-C", self.root, "-c", "user.name=Test",
                                        "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false",
                                        "-c", "tag.gpgsign=false", "-c", "core.hooksPath=/dev/null", *args],
                                       text=True).strip()

    def proof(self, name, text):
        path = self.directory / name
        path.write_text(text)
        return {"observed": text, "status": "passed", "evidence": name, "sha256": acceptance.digest(path)}

    def commit(self):
        self.git("add", ".")
        self.git("commit", "-qm", "Fixture")

    def freeze(self):
        self.git("tag", "v9.2.0")
        plan = self.directory / "acceptance-plan.json"
        plan.write_text(json.dumps(self.plan))
        self.commit()
        self.audit["buildSourceCommit"] = self.git("rev-parse", "HEAD")
        audit = self.directory / "artifact-audit.json"
        audit.write_text(json.dumps(self.audit))
        self.receipt.update(buildSourceCommit=self.audit["buildSourceCommit"],
                            planSHA256=acceptance.digest(plan), auditSHA256=acceptance.digest(audit))
        self.save_receipt()

    def save_receipt(self):
        (self.directory / "acceptance.json").write_text(json.dumps(self.receipt))
        self.commit()

    def check(self):
        self.report["errors"] = []
        acceptance.check_candidate(self.root, self.report, self.assets)

    def test_complete_feature_and_manual_boundary(self):
        self.plan["cases"].append(dict(self.case, id="real", kind="manual", automatedCase="save",
                                       limitation="External device"))
        self.receipt["results"].append(dict(self.proof("device.txt", "Opened on device"),
                                            id="real", observer="Owner"))
        self.freeze()
        self.check()
        self.assertEqual(self.report["errors"], [])
        self.assertEqual(self.report["acceptance"]["passed"], 2)

    def test_candidate_command_requires_a_plan_and_actual_results(self):
        info = self.root / "Resources/Info.plist"
        info.parent.mkdir()
        info.write_bytes(plistlib.dumps({"CFBundleShortVersionString": "9.2.1", "CFBundleVersion": "42"}))
        help_source = self.root / "Sources/CountdownManager/WhatsNew.swift"
        help_source.parent.mkdir(parents=True)
        help_source.write_text('static let releaseID = "9.2.1"')
        (self.directory / "current.png").write_bytes(b"fixture")
        (self.root / "README.md").write_text('9.2.1\n<img src="docs/images/v9.2.1/current.png">')
        self.freeze()
        args = [sys.executable, "-B", check_release.__file__, "--root", self.root, "--candidate", self.assets]
        success = subprocess.run(args, text=True, capture_output=True, check=True)
        self.assertEqual(json.loads(success.stdout)["decision"], "passed")
        self.receipt["results"] = []
        self.save_receipt()
        blocked = subprocess.run(args, text=True, capture_output=True)
        self.assertEqual(blocked.returncode, 1)
        self.assertEqual(json.loads(blocked.stdout)["decision"], "blocked")

    def test_manual_observation_cannot_replace_the_automated_case(self):
        self.case.update(kind="manual", automatedCase="missing", limitation="Native input")
        self.receipt["results"][0]["observer"] = "Owner"
        self.plan["noBehaviourChangeReason"] = "Existing behaviour"
        self.freeze()
        self.check()
        self.assertIn("automated product case", self.report["errors"][0])

    def test_rewriting_the_frozen_plan_is_rejected(self):
        self.freeze()
        path = self.directory / "acceptance-plan.json"
        self.case["expected"] = "Changed after the run"
        path.write_text(json.dumps(self.plan))
        self.receipt["planSHA256"] = acceptance.digest(path)
        self.save_receipt()
        with self.assertRaisesRegex(ValueError, "frozen"):
            self.check()

    def test_no_automated_test_for_feature(self):
        self.case.pop("test")
        self.freeze()
        self.check()
        self.assertIn("Missing test", self.report["errors"][0])

    def test_unchanged_test_file_for_new_behaviour(self):
        self.commit()
        self.freeze()
        self.check()
        self.assertIn("not added or strengthened", self.report["errors"][0])

    def test_missing_test_function(self):
        self.source.write_text("// func testSave()\nfunc other() {}")
        self.freeze()
        self.check()
        self.assertIn("absent", self.report["errors"][0])

    def test_result_must_match_the_plan_exactly(self):
        self.freeze()
        case = self.receipt["results"][0]
        for results in ([], [case, case], [dict(case, id="different")]):
            self.receipt["results"] = results
            self.save_receipt()
            with self.assertRaises(ValueError):
                self.check()

    def test_empty_failed_skipped_or_unrelated_execution(self):
        self.freeze()
        result = self.receipt["results"][0]
        for change in ({"executed": 0}, {"failed": 1}, {"skipped": 1}, {"test": "other"},
                       {"status": "inconclusive"}, {"status": "flaky"}, {"executed": True},
                       self.proof("wrong.txt", "another test passed")):
            with self.subTest(change=change):
                self.receipt["results"] = [dict(result, **change)]
                self.save_receipt()
                self.check()
                self.assertTrue(self.report["errors"])

    def test_fix_needs_a_reproduction_of_the_same_fault(self):
        self.case["kind"] = "fix"
        self.freeze()
        self.check()
        self.assertIn("reproduction", self.report["errors"][0])
        self.receipt["results"][0]["reproduction"] = dict(
            self.proof("before.txt", "testSave rejected the old value"), status="reproduced", test=self.test)
        self.save_receipt()
        self.check()
        self.assertEqual(self.report["errors"], [])

    def test_missing_or_negative_verdict(self):
        self.freeze()
        review = self.receipt["checks"].pop("coverage")
        self.save_receipt()
        with self.assertRaisesRegex(ValueError, "verdicts"):
            self.check()
        self.receipt["checks"]["coverage"] = dict(review, status="changes required")
        self.save_receipt()
        self.check()
        self.assertIn("coverage", self.report["errors"][0])

    def test_missing_and_modified_evidence(self):
        self.freeze()
        log = self.directory / "run.txt"
        log.unlink()
        self.commit()
        self.check()
        self.assertIn("Missing", self.report["errors"][0])
        log.write_text("altered")
        self.commit()
        self.check()
        self.assertIn("digest mismatch", self.report["errors"][0])

    def test_stale_receipt_or_different_asset(self):
        self.freeze()
        self.receipt["planSHA256"] = "stale"
        self.save_receipt()
        with self.assertRaisesRegex(ValueError, "Stale"):
            self.check()
        (self.assets / "appcast.xml").write_bytes(b"modified")
        with self.assertRaisesRegex(ValueError, "asset"):
            self.check()

    def test_stale_source(self):
        self.freeze()
        self.source.write_text("func testSave() {}")
        self.commit()
        with self.assertRaisesRegex(ValueError, "inputs changed"):
            self.check()


if __name__ == '__main__':
    unittest.main()
