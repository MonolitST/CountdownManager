#!/usr/bin/env python3
"""Check a Countdown Archive v1 offline (Python 3.9+), without extracting files.

Checks the stored ZIP transport, hashes, known JSON shapes, references and counts.
The application owns YAML parsing and business rules. Hashes cannot prove authorship.
"""
import argparse
import binascii
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import struct
import sys
from typing import NamedTuple
import uuid

MAX_BYTES = (1 << 63) - 1
CHUNK = 512 * 1024
MANIFEST, INDEX = "manifest.json", "checksums.json"
EVENTS, RECORDS = "data/events.json", "data/records.json"
MONEY, BALANCE = "data/money.json", "data/money-balance.json"
CONFIG, PREFS = "settings/config.yaml", "settings/preferences.json"
LIMITS = {MANIFEST: 65536, INDEX: 16 << 20, CONFIG: 256 << 10,
          **dict.fromkeys((EVENTS, RECORDS, MONEY, BALANCE, PREFS), 64 << 20)}
IMAGES = set("png jpg jpeg heic heif gif webp tif tiff bmp avif dng".split())


class Invalid(ValueError):
    pass


class Member(NamedTuple):
    offset: int
    size: int
    crc: int
    flags: int


def require(condition, reason):
    if not condition:
        raise Invalid(reason)


def blocks(file, size):
    while size:
        block = file.read(min(size, CHUNK))
        require(block, "truncated archive")
        yield block
        size -= len(block)


def unpack(file, layout):
    return struct.unpack(layout, file.read(struct.calcsize(layout)))


def directory(file, size):
    # A general ZIP reader can allocate the full directory before exposing its count.
    # Only one disk and the fixed ZIP64 records emitted by the writer are supported.
    end = size - 64 - 22
    file.seek(end)
    tag, disk, start, here, count, length, offset, comment = unpack(file, "<4s4H2IH")
    require((tag, disk, start, here, comment) == (b"PK\x05\x06", 0, 0, count, 64), "invalid ZIP end")
    if count == 65535 or 0xffffffff in (length, offset):
        end -= 76
        require(end >= 0, "truncated ZIP64 end")
        file.seek(end)
        tag, n, disk, start, here, count64, length64, offset64 = unpack(file, "<4sQ4xII4Q")
        require((tag, n, disk, start, here) == (b"PK\x06\x06", 44, 0, 0, count64)
                and unpack(file, "<4sIQI") == (b"PK\x06\x07", 0, end, 1), "invalid ZIP64 end")
        require((count, length, offset) == (min(count64, 65535), min(length64, 0xffffffff),
                                            min(offset64, 0xffffffff)), "inconsistent ZIP64 end")
        count, length, offset = count64, length64, offset64
    require(7 <= count <= 100_000 and offset + length == end and 46 * count <= length <= 201 * count,
            "invalid ZIP directory bounds")
    file.seek(0)
    seal = hashlib.sha256()
    for block in blocks(file, size - 64):
        seal.update(block)
    require(file.read(64) == seal.hexdigest().encode("ascii"), "invalid archive seal")
    file.seek(offset)
    entries = {}
    for _ in range(count):
        name, entry = header(file, central=True)
        require(name not in entries, "duplicate member")
        require(name in LIMITS or re.fullmatch(r"(attachments|resources)/(events|records)/[0-9A-F-]{36}", name),
                "unexpected member")
        require(entry.size <= LIMITS.get(name, size), "oversized member")
        entries[name] = entry
    require(file.tell() == end and LIMITS.keys() - {BALANCE} <= entries.keys(), "incomplete directory")
    return offset, entries


def header(file, central):
    offset = file.tell()
    if central:
        tag, flags, method, crc, packed, size, names, extra, comment, disk, attrs, offset = unpack(
            file, "<4s4xHH4xIIIHHHH2xII")
        require(not comment and not disk and not attrs & 0x10
                and stat.S_IFMT(attrs >> 16) in (0, stat.S_IFREG), "not a regular member")
    else:
        tag, flags, method, crc, packed, size, names, extra = unpack(file, "<4s2xHH4xIIIHH")
    require(tag == (b"PK\x01\x02" if central else b"PK\x03\x04") and flags in (0, 0x800)
            and method == 0 and 0 < names < 128, "invalid stored member")
    name = file.read(names).decode("ascii")
    # ZIP64 extends the marked fields in this order. No alternative path fields.
    fields = (size, packed, offset) if central else (size, packed)
    n = fields.count(0xffffffff)
    require(extra == (4 + n * 8 if n else 0), "invalid ZIP extra field")
    if n:
        require(unpack(file, "<HH") == (1, n * 8), "invalid ZIP64 extra field")
        values = iter(unpack(file, "<" + "Q" * n))
        size, packed, *extended = [next(values) if x == 0xffffffff else x for x in fields]
        if extended:
            offset = extended[0]
    require(packed == size, "inconsistent stored size")
    return name, Member(offset, size, crc, flags)


def unique_object(pairs):
    obj = dict(pairs)
    require(len(obj) == len(pairs), "duplicate JSON key")
    return obj


def integer(text):
    require(len(text) <= 20, "invalid integer")
    number = int(text)
    require(-(1 << 63) <= number <= MAX_BYTES, "invalid integer")
    return number


def documents(file, offset, entries):
    file.seek(0)
    docs, digests = {}, {}
    for key, entry in sorted(entries.items(), key=lambda pair: pair[1].offset):
        require(header(file, central=False) == (key, entry), "inconsistent ZIP headers")
        require(file.tell() + entry.size <= offset, "member outside data section")
        digest, crc = hashlib.sha256(), 0
        data = bytearray() if key in LIMITS else None
        for block in blocks(file, entry.size):
            digest.update(block)
            crc = binascii.crc32(block, crc)
            if data is not None:
                data.extend(block)
        require(crc == entry.crc, "member CRC mismatch")
        if key != INDEX:
            digests[key] = digest.hexdigest()
        if data is not None:
            text = data.decode("utf-8")
            require(text, "empty document")
            if key != CONFIG:
                docs[key] = json.loads(text, object_pairs_hook=unique_object, parse_int=integer,
                                       parse_float=integer, parse_constant=integer)
    require(file.tell() == offset and docs.pop(INDEX) == digests, "content index mismatch")
    return docs


def shape(value, required, optional=None):
    allowed = required | (optional or {})
    require(type(value) is dict and required.keys() <= value.keys() <= allowed.keys()
            and all(type(item) is allowed[key] for key, item in value.items()), "invalid JSON fields")


def identity(value):
    require(isinstance(value, str) and len(value) == 36
            and str(uuid.UUID(value)) == value.lower(), "invalid UUID")
    return value.upper()


def ids(rows, unique=True):
    require(isinstance(rows, list) and all(isinstance(row, dict) for row in rows), "invalid collection")
    keys = {identity(row.get("id")) for row in rows}
    require(not unique or len(keys) == len(rows), "duplicate UUID")
    return keys


def check_day(value):
    shape(value, dict(year=int, month=int, day=int))
    # CountdownCore.Day uses Foundation's Gregorian calendar in GMT, including
    # its Julian dates before 1582-10-15. datetime.date is proleptic Gregorian.
    y, m, d = value["year"], value["month"], value["day"]
    require(1 <= y <= 9999 and 1 <= m <= 12, "invalid civil date")
    leap = y % 4 == 0 and (y < 1582 or y % 100 != 0 or y % 400 == 0)
    days = (31, 29 if leap else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31)
    require(1 <= d <= days[m - 1] and not (y == 1582 and m == 10 and 5 <= d <= 14), "invalid civil date")


def check_items(rows, group, files, summary):
    events = group == "events"
    for row in rows:
        base = dict(id=str, title=str)
        collections = dict(subtasks=list, links=list, attachments=list)
        if row.get("note") is None:
            row.pop("note", None)
        if events:
            if row.get("subtasks") is None:
                row.pop("subtasks", None)
            shape(row, dict(base, date=dict, emoji=str), dict(collections, note=str, showsWeather=bool,
                  keepsAfterDate=bool, usesAutomaticTitle=bool, isDay=bool))
            check_day(row["date"])
        else:
            shape(row, base | collections, dict(note=str))
        tasks, links, attachments = row.get("subtasks", []), row.get("links", []), row.get("attachments", [])
        ids(tasks, unique=not events)  # Legacy event snapshots may repeat task IDs.
        ids(links)
        ids(attachments)
        summary["tasks"] += len(tasks)
        summary["links"] += len(links)
        for task in tasks:
            shape(task, dict(id=str, text=str, isCompleted=bool))
        for link in links:
            shape(link, dict(id=str, address=str, name=str))
        for item in attachments:
            shape(item, dict(id=str, name=str, byteCount=int))
            uid, name = identity(item["id"]), item["name"]
            require(name not in ("", ".", "..", ".countdown-attachment-" + uid)
                    and not set("/\\\0").intersection(name) and item["byteCount"] >= 0, "unsafe file metadata")
            # byteCount describes import time. External edits can change the stored size.
            key = f"attachments/{group}/{uid}"
            metadata = (name, item["byteCount"])
            require(key not in files or (events and files[key] == metadata), "conflicting attachment")
            files[key] = metadata


def is_image(name):
    # Match NSString.pathExtension for a single filename. A leading dot and
    # dots following "." or ".." do not introduce an extension.
    stem, _, suffix = name.rpartition(".")
    return stem not in ("", ".", "..") and suffix.lower() in IMAGES


def validate(docs, entries):
    manifest = docs[MANIFEST]
    shape(manifest, dict(format=str, version=int, appVersion=str, created=str, summary=dict))
    require(manifest["format"] == "Countdown Archive" and manifest["version"] == 1, "unsupported archive")
    version = manifest["appVersion"]
    require(len(version) <= 40 and re.fullmatch(r"[0-9]+(\.[0-9]+){0,3}", version), "invalid app version")
    datetime.datetime.strptime(manifest["created"], "%Y-%m-%dT%H:%M:%SZ")
    prefs = docs[PREFS]
    shape(prefs, dict(language=str, appearance=str, weatherEnabled=bool, location=str, keepAwake=bool,
                      eventLists=dict, recordLists=dict))
    for mapping in (prefs["eventLists"], prefs["recordLists"]):
        require(all(identity(key) and type(value) is bool for key, value in mapping.items()), "invalid preference")
    events, records, operations = docs[EVENTS], docs[RECORDS], docs[MONEY]
    primary = events.pop("primaryID", None) if isinstance(events, dict) else None
    shape(events, dict(items=list))
    items = events["items"]
    event_ids = ids(items)
    require(primary is None or identity(primary) in event_ids, "missing primary event")
    ids(records)
    ids(operations)
    for op in operations:
        shape(op, dict(id=str, kind=str, day=dict, amount=int, note=str))
        check_day(op["day"])
    if BALANCE in docs:
        checkpoint = docs[BALANCE]
        shape(checkpoint, dict(amount=int, day=dict, reconciledOperationIDs=list))
        check_day(checkpoint["day"])
        reconciled = checkpoint["reconciledOperationIDs"]  # May include deleted operations.
        require(len({identity(key) for key in reconciled}) == len(reconciled), "duplicate reconciliation")
    size = sum(entry.size for key, entry in entries.items() if key not in (INDEX, MANIFEST))
    summary = dict(events=len(items), records=len(records), operations=len(operations), hasBalance=BALANCE in docs,
                   bytes=size, tasks=0, links=0)
    files = {}
    check_items(items, "events", files, summary)
    check_items(records, "records", files, summary)
    resources = {key for key in entries if key.startswith("resources/")}
    require(entries.keys() - LIMITS.keys() - resources == files.keys(), "attachment reference mismatch")
    for key in resources:
        require(entries[key].size and key.replace("resources/", "attachments/") in files, "invalid resource fork")
    images = sum(is_image(name) for name, _ in files.values())
    summary.update(images=images, otherFiles=len(files) - images)
    shape(manifest["summary"], {key: type(value) for key, value in summary.items()})
    require(manifest["summary"] == summary, "summary mismatch")
    return manifest


def check(path, max_bytes=MAX_BYTES):
    require(stat.S_ISREG(path.lstat().st_mode), "expected a regular file")
    with path.open("rb") as file:
        info = os.fstat(file.fileno())
        require(stat.S_ISREG(info.st_mode) and 86 <= info.st_size <= min(MAX_BYTES, max_bytes), "invalid archive size")
        offset, entries = directory(file, info.st_size)
        return validate(documents(file, offset, entries), entries)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--max-bytes", type=int, default=MAX_BYTES, help="reject larger files before reading")
    args = parser.parse_args()
    try:
        print(json.dumps(check(args.archive, args.max_bytes), sort_keys=True))
    except (ValueError, OSError, OverflowError, RecursionError, struct.error) as error:
        reason = str(error) if isinstance(error, Invalid) else "unreadable file or invalid data"
        print(f"Archive check failed: {reason}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
