#!/usr/bin/env python3
"""Isolated Countdown Archive transport checks. All inputs are synthetic."""
import hashlib
import io
import json
from pathlib import Path
import stat
import struct
import subprocess
import sys
import tempfile
import unittest
import warnings
import zipfile

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
sys.path.insert(0, str(SCRIPTS))
import check_countdown_archive as checker

EVENT = "AAAAAAAA-1111-2222-3333-444444444444"
RECORD = "BBBBBBBB-1111-2222-3333-444444444444"
FILE = "CCCCCCCC-1111-2222-3333-444444444444"
PHOTO = "attachments/events/" + FILE
OTHER = "attachments/records/" + FILE
FORK = "resources/events/" + FILE
DAY = dict(year=2026, month=5, day=3)


def encode(value):
    return value if isinstance(value, bytes) else json.dumps(value).encode()


def seal(data):
    return data[:-64] + hashlib.sha256(data[:-64]).hexdigest().encode()


def sample():
    event = dict(id=EVENT, title="Trip", date=DAY, emoji="🚲",
                 subtasks=[dict(id=EVENT, text="Pack", isCompleted=False)],
                 links=[dict(id=EVENT, address="https://example.org", name="Site")],
                 attachments=[dict(id=FILE, name="Map.PNG", byteCount=3)])
    record = dict(id=RECORD, title="Note", subtasks=[], links=[],
                  attachments=[dict(id=FILE, name="Empty.bin", byteCount=0)])
    prefs = dict(language="en", appearance="light", weatherEnabled=False, location="automatic",
                 keepAwake=True, eventLists={EVENT: True}, recordLists={})
    return {"data/events.json": dict(items=[event], primaryID=EVENT.lower()), "data/records.json": [record],
            "data/money.json": [dict(id=EVENT, day=DAY, amount=40, kind="income", note="")],
            "data/money-balance.json": dict(day=DAY, amount=100, reconciledOperationIDs=[RECORD]),
            "settings/config.yaml": b"version: 1\n", "settings/preferences.json": prefs,
            PHOTO: b"externally edited", OTHER: b"", FORK: b"\0binary\xff"}


def archive(payload, *, change=None, summary=None, stale=None, duplicate=None, symlink=None, compressed=False,
            zip64=False):
    # Recompute payload length, all SHA-256s, ZIP CRCs and seal even for negative fixtures.
    entries = {name: encode(value) for name, value in payload.items()}
    counts = dict(events=1, records=1, tasks=1, links=1, images=1, otherFiles=1, operations=1,
                  hasBalance="data/money-balance.json" in entries, bytes=sum(map(len, entries.values())))
    counts.update(summary or {})
    manifest = dict(format="Countdown Archive", version=1, appVersion="1.2.3", created="2026-10-01T14:00:00Z",
                    summary=counts)
    manifest.update(change or {})
    entries["manifest.json"] = encode(manifest)
    hashes = {name: hashlib.sha256(data).hexdigest() for name, data in entries.items()}
    if stale:
        hashes[stale] = "0" * 64
    entries["checksums.json"] = encode(hashes)
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as target:
        for name, data in entries.items():
            member = zipfile.ZipInfo(name)
            if name == symlink:
                member.external_attr = (stat.S_IFLNK | 0o777) << 16
            if compressed:
                member.compress_type = zipfile.ZIP_DEFLATED
            if name == PHOTO and zip64:
                with target.open(member, "w", force_zip64=True) as stream:
                    stream.write(data)
                local = member.header_offset
            else:
                target.writestr(member, data)
        if duplicate:
            with warnings.catch_warnings():
                warnings.simplefilter("ignore", UserWarning)
                target.writestr(duplicate, entries[duplicate])
        target.comment = b"0" * 64
    raw = bytearray(buffer.getvalue())
    if zip64:
        # Python 3.9 writes the extended sizes but omits both markers for a small fixture.
        struct.pack_into("<H", raw, local + 4, 45)
        struct.pack_into("<II", raw, local + 18, 0xffffffff, 0xffffffff)
    return seal(raw)


class ArchiveChecks(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name) / "sample.countdown"

    def reject(self, data, reason):
        self.path.write_bytes(data)
        with self.assertRaisesRegex(checker.Invalid, reason):
            checker.check(self.path)

    def test_cli_streams_zip64_attachment_and_only_returns_manifest(self):
        payload = sample()
        payload[PHOTO] = b"\xff" * (2 * checker.CHUNK + 71)
        data = archive(payload, zip64=True)
        self.path.write_bytes(data)
        command = [sys.executable, "-B", str(SCRIPTS / "check_countdown_archive.py"), str(self.path)]
        result = subprocess.run(command, check=True, capture_output=True)
        with zipfile.ZipFile(self.path) as source:
            self.assertEqual(json.loads(result.stdout), json.loads(source.read("manifest.json")))
        limited = subprocess.run(command + ["--max-bytes", str(len(data) - 1)], capture_output=True)
        self.assertEqual(limited.returncode, 1)
        self.assertIn(b"invalid archive size", limited.stderr)
        self.assertEqual(limited.stdout, b"")
        self.assertEqual(self.path.read_bytes(), data)
        self.assertEqual(list(self.path.parent.iterdir()), [self.path])

    def test_minimal_profile(self):
        values = sample()
        minimal = {"data/events.json": {"items": []}, "data/records.json": [], "data/money.json": [],
                   "settings/preferences.json": values["settings/preferences.json"],
                   "settings/config.yaml": values["settings/config.yaml"]}
        zero = dict(events=0, records=0, tasks=0, links=0, images=0, otherFiles=0, operations=0)
        self.path.write_bytes(archive(minimal, summary=zero))
        self.assertEqual(checker.check(self.path)["summary"]["events"], 0)

    def test_optional_balance_and_resource_forks(self):
        payload = sample()
        del payload["data/money-balance.json"], payload[FORK]
        self.path.write_bytes(archive(payload))
        self.assertFalse(checker.check(self.path)["summary"]["hasBalance"])
        payload["resources/records/" + FILE] = b"another fork"
        self.path.write_bytes(archive(payload))
        self.assertEqual(checker.check(self.path)["summary"]["otherFiles"], 1)
        for key, value in [(FORK, b""), ("resources/records/" + EVENT, b"orphan")]:
            self.reject(archive({**payload, key: value}), "invalid resource fork")

    def test_invalid_seal_crc_and_digests(self):
        data = archive(sample())
        broken = data.replace(b"externally edited", b"externally EDITED")
        self.reject(broken, "seal")
        self.reject(seal(broken), "CRC")
        for key in (PHOTO, FORK, OTHER, "data/events.json", "manifest.json", "extra"):
            self.reject(archive(sample(), stale=key), "content index")
        self.reject(data[:-1], "ZIP end")

    def test_member_restrictions_with_valid_seal(self):
        for key in ("../file", "/file", "a\\b", "unknown", "attachments/events/other"):
            self.reject(archive({**sample(), key: b"x"}), "unexpected member")
        self.reject(archive(sample(), duplicate=PHOTO), "duplicate member")
        self.reject(archive(sample(), symlink=PHOTO), "regular member")
        self.reject(archive(sample(), compressed=True), "stored member")
        self.reject(archive({**sample(), "settings/config.yaml": b"x" * 262145}), "oversized member")
        data = bytearray(archive(sample()))
        data[30] = ord("X")  # Only the local header changed.
        self.reject(seal(data), "inconsistent ZIP headers")

    def test_excessive_zip64_count_before_reading_contents(self):
        data = archive(sample())
        offset = len(data) - 86
        end = bytearray(data[offset:])
        struct.pack_into("<HH", end, 8, 65535, 65535)
        length, start = struct.unpack_from("<II", end, 12)
        record = struct.pack("<4sQHHIIQQQQ", b"PK\x06\x06", 44, 45, 45, 0, 0, 100001, 100001, length, start)
        locator = struct.pack("<4sIQI", b"PK\x06\x07", 0, offset, 1)
        self.reject(seal(data[:offset] + record + locator + end), "directory bounds")

    def test_strict_manifest_and_counts(self):
        for change in (dict(version=True), dict(version=2), dict(format="other"), dict(appVersion="x"),
                       dict(extra=True)):
            self.reject(archive(sample(), change=change), "archive|version|fields")
        for field in "events records tasks links operations images otherFiles bytes hasBalance".split():
            self.reject(archive(sample(), summary={field: 0}), "summary|fields")
        self.reject(archive(sample(), summary={"events": True}), "fields")

    def test_malformed_documents_with_recomputed_hashes(self):
        self.reject(archive({**sample(), "data/events.json": b'{"items":[],"items":[]}'}), "duplicate JSON")
        payload = sample()
        del payload["settings/preferences.json"]
        self.reject(archive(payload), "incomplete directory")
        payload = sample()
        payload["settings/preferences.json"]["updater"] = True
        self.reject(archive(payload), "fields")
        payload = sample()
        payload["data/events.json"]["primaryID"] = RECORD
        self.reject(archive(payload), "missing primary")
        payload["data/money.json"].append(payload["data/money.json"][0])
        payload["data/events.json"]["primaryID"] = EVENT
        self.reject(archive(payload), "duplicate UUID")

    def test_foundation_image_names(self):
        for name, images in [(".jpg", 0), ("..jpg", 0), ("...jpg", 0), ("....jpg", 1),
                             (".....jpg", 1), ("Trip.JPG", 1), ("README", 0), ("photo.jpg.", 0)]:
            with self.subTest(name=name):
                payload = sample()
                payload["data/events.json"]["items"][0]["attachments"][0]["name"] = name
                self.path.write_bytes(archive(payload, summary=dict(images=images, otherFiles=2 - images)))
                self.assertEqual(checker.check(self.path)["summary"]["images"], images)

    def test_foundation_civil_dates(self):
        payload = sample()
        for year, month, day in [(1500, 2, 29), (1582, 10, 4), (1582, 10, 15), (2000, 2, 29)]:
            payload["data/money.json"][0]["day"] = dict(year=year, month=month, day=day)
            self.path.write_bytes(archive(payload))
            self.assertEqual(checker.check(self.path)["summary"]["operations"], 1)
        for year, month, day in [(0, 2, 29), (1501, 2, 29), (1582, 10, 5), (1582, 10, 10),
                                 (1582, 10, 14), (1900, 2, 29), (2026, 4, 31), (10000, 1, 1)]:
            payload["data/money.json"][0]["day"] = dict(year=year, month=month, day=day)
            self.reject(archive(payload), "civil date")

    def test_older_event_rows_and_repeated_task_ids(self):
        payload = sample()
        task = dict(id=RECORD, text="Legacy item", isCompleted=True)
        payload["data/events.json"]["items"].append(
            dict(id=RECORD, title="Old", date=DAY, emoji="", subtasks=[task, task]))
        self.path.write_bytes(archive(payload, summary=dict(events=2, tasks=3)))
        self.assertEqual(checker.check(self.path)["summary"]["tasks"], 3)

    def test_missing_misplaced_and_unsafe_attachments(self):
        payload = sample()
        del payload[PHOTO]
        self.reject(archive(payload), "reference mismatch")
        self.reject(archive({**payload, "attachments/records/" + RECORD: b"x"}), "reference mismatch")
        for field, value in (("name", ".."), ("name", "a/b"), ("name", "a\\b"), ("name", "\0"),
                             ("name", ".countdown-attachment-" + FILE), ("byteCount", -1), ("byteCount", True)):
            payload = sample()
            payload["data/events.json"]["items"][0]["attachments"][0][field] = value
            self.reject(archive(payload), "metadata|fields")

    def test_only_events_can_share_consistent_metadata(self):
        payload = sample()
        events = payload["data/events.json"]["items"]
        events.append(dict(events[0], id=RECORD, subtasks=[], links=[]))
        self.path.write_bytes(archive(payload, summary={"events": 2}))
        self.assertEqual(checker.check(self.path)["summary"]["images"], 1)
        events[1]["attachments"] = [dict(events[0]["attachments"][0], byteCount=44)]
        self.reject(archive(payload, summary={"events": 2}), "conflicting attachment")
        payload = sample()
        records = payload["data/records.json"]
        records.append(dict(records[0], id=EVENT))
        self.reject(archive(payload, summary={"records": 2}), "conflicting attachment")


if __name__ == "__main__":
    unittest.main()
