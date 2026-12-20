#!/usr/bin/env python3
"""Build-output verification, not a signing or release approval."""
from pathlib import Path
import hashlib
import json
import sys
import zipfile

bundle = Path(sys.argv[1])
root = Path(__file__).resolve().parents[2]
assert bundle.is_file(), "No release AAB"
with zipfile.ZipFile(bundle) as archive:
    entries = set(archive.namelist())
    assert "base/manifest/AndroidManifest.xml" in entries
    assert any(n.startswith("base/dex/classes") and n.endswith(".dex") for n in entries)
    assert archive.testzip() is None, "Corrupted bundle member"
    for kind, source, count in [
        ("music", "BuiltInMusic", 100),
        ("effects", "BuiltInSounds", 500),
    ]:
        directory = root / "ios/VideoEditApp" / source
        prefix = f"base/assets/{kind}/"
        actual = archive.read(prefix + "catalog.json")
        assert actual == (directory / "catalog.json").read_bytes(), kind
        tracks = json.loads(actual)["tracks"]
        assert len(tracks) == count
        names = {prefix + t["file"] for t in tracks}
        assert len(names) == count and names <= entries
        for track in tracks:
            member = prefix + track["file"]
            with archive.open(member) as packaged, (directory / track["file"]).open("rb") as original:
                assert hashlib.file_digest(packaged, "sha256").digest() == hashlib.file_digest(original, "sha256").digest(), member
    assert not any("/assets/ResourcesLite/" in n for n in entries)
print(f"Unsigned release bundle: {bundle.stat().st_size:,} bytes; 600 audio assets and catalogs match Apple originals byte-for-byte.")
print("Release signing, Play Console declarations, device compatibility and feature parity still require independent approval.")
