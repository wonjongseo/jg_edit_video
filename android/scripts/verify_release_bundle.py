#!/usr/bin/env python3
"""Build-output verification, not a signing or release approval."""
from pathlib import Path
import hashlib
import json
import sys
import struct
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
    assert archive.read("base/assets/stickers/StickerPack.json") == (root / "ios/VideoEditApp/StickerPack.json").read_bytes()
    assert len(json.loads(archive.read("base/assets/stickers/StickerPack.json"))) == 225
    # Every shipped 64-bit native ELF LOAD segment must meet Android's 16 KiB alignment.
    native = sorted(n for n in entries if n.startswith(("base/lib/arm64-v8a/", "base/lib/x86_64/")) and n.endswith(".so"))
    assert any(n.startswith("base/lib/arm64-v8a/") for n in native), "Missing ARM64 native libraries"
    for name in native:
        with archive.open(name) as lib:
            header = lib.read(64)
            assert header[:4] == b"\x7fELF" and header[4:6] == b"\x02\x01", name
            phoff = struct.unpack_from("<Q", header, 32)[0]
            entsize, count = struct.unpack_from("<HH", header, 54)
            assert entsize >= 56 and 0 < count < 1024, name
            lib.seek(phoff)
            loads = 0
            for _ in range(count):
                ph = lib.read(entsize)
                if struct.unpack_from("<I", ph)[0] == 1:
                    loads += 1
                    offset, address = struct.unpack_from("<QQ", ph, 8)
                    alignment = struct.unpack_from("<Q", ph, 48)[0]
                    assert alignment >= 16384 and (offset - address) % 16384 == 0, (name, alignment)
            assert loads, name
    print(f"Verified {len(native)} 64-bit ELF libraries for 16 KiB segment alignment; APK packaging/device page-size tests remain separate.")
print(f"Unsigned release bundle: {bundle.stat().st_size:,} bytes; 600 audio assets and catalogs match Apple originals byte-for-byte.")
print("Release signing, Play Console declarations, device compatibility and feature parity still require independent approval.")
