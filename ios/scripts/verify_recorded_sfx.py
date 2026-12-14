"""QA-85: asset integrity, source licensing, localization and edition boundaries."""
import concurrent.futures
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys

app = Path(__file__).resolve().parents[1] / "VideoEditApp"
full = app / "BuiltInSounds"
lite = app / "ResourcesLite" / "BuiltInSounds"
doc = json.loads((full / "catalog.json").read_text())
assert doc == json.loads((lite / "catalog.json").read_text())
assert doc["schema_version"] == 1 and doc["pack_id"] == "frame_recorded_sfx_v1"
rows = doc["tracks"]
assert len(rows) == 500 and sum(row["lite"] for row in rows) == 50
assert len({row["category_id"] for row in rows}) == 13
assert {r["category_id"] for r in rows} == {r["category_id"] for r in rows if r["lite"]}
# QA-81's shipped 200 entries (including old titles, source and audio hashes, Lite choices) must not change.
baseline = json.dumps(rows[:200], sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode()
assert hashlib.sha256(baseline).hexdigest() == "4640217bfbebaee9ade96c6cefaf1a8e6f50dd5825f8c8de7c37c1bb791d9561"
from collections import Counter
assert Counter(r["category_id"] for r in rows) == {
    "recorded_people":45, "recorded_animals":30, "recorded_nature":45,
    "recorded_home":50, "recorded_kitchen":35, "recorded_movement":55,
    "recorded_impact":50, "recorded_vehicles":25, "recorded_technology":35,
    "recorded_bells":30, "recorded_comic":40, "recorded_horror":30, "recorded_action":30,
}
assert sum(r["lite"] for r in rows[200:]) == 20

langs = {"ko", "en", "ja", "zh-Hans", "es", "fr", "de"}
for lang in langs:
    new_titles = [r["title"][lang] for r in rows[200:]]
    assert len(set(new_titles)) == 300 and not set(new_titles).intersection(r["title"][lang] for r in rows[:200])
for field in ("id", "file"):
    assert len({row[field] for row in rows}) == 500
for field in ("original_sha256", "freesound_id"):
    assert len({row["source"][field] for row in rows}) == 500
assert len({r["processing"]["sha256"] for r in rows}) == 500
for r in rows:
    source, processing = r["source"], r["processing"]
    sid = source["freesound_id"]
    assert sid.isdigit() and r["id"] == "frame_recorded_sfx_v1_" + sid
    assert r["type"] == "effect" and r["file"] == f"full_m4a/frame_sfx_recorded_{sid}.m4a"
    assert source["url"] == f"https://freesound.org/s/{sid}/"
    assert source["license"] == "CC0-1.0" and source["dataset"] == "FSD50K"
    assert source["author"] and source["title"] and re.fullmatch(r"[a-f0-9]{64}", source["original_sha256"])
    for key in ("title", "category"):
        assert set(r[key]) == langs and all(v.strip() for v in r[key].values())
    assert 0 < r["duration_seconds"] <= 18.1
    assert processing["channels"] in (1, 2) and processing["sample_rate"] == 44100 and processing["codec"] == "AAC-LC"
    content = (full / r["file"]).read_bytes()
    assert hashlib.sha256(content).hexdigest() == processing["sha256"], r["id"]
    if r["lite"]:
        assert (lite / r["file"]).read_bytes() == content
    else:
        assert not (lite / r["file"]).exists()
for root, tracks in [(full, rows), (lite, [r for r in rows if r["lite"]])]:
    assert {f.relative_to(root).as_posix() for f in (root/"full_m4a").iterdir()} == {r["file"] for r in tracks}
    assert (root/"SOURCES.md").is_file()
project = (app.parent / "VideoEditApp.xcodeproj/project.pbxproj").read_text()
assert project.count("BuiltInSounds in Resources") == 2
# Debug Lite, Release Lite, Development Lite and Development Lite NoAds.
assert project.count("BuiltInMusic, BuiltInSounds,") == 4
assert project.count("ResourcesLite, );") == 2
catalog = (app/"Models/AudioCatalog.swift").read_text()
source = (app/"Models/ProjectLibrary.swift").read_text()
assert "static let all = music + effects" in catalog and "static let libraryEffects = effects" in catalog
assert "recordedEffectDescriptors + legacyEffects" in catalog
assert "func renderSound" not in source and "func soundEffect(" not in source
assert "AudioCatalog.resourceURL(for: entry)" in source
print("QA-85 recorded SFX: 500 unique CC0 sources, 13 categories, 7 locales, 50 byte-identical Lite files, checksums, retired asset and build boundaries: OK.")
if "--require-decode" in sys.argv:
    assert shutil.which("ffmpeg") and shutil.which("ffprobe")
    def decode(row):
        path = full / row["file"]
        data = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_streams", "-show_format", "-of", "json", str(path)]))
        stream = data["streams"][0]
        assert stream["codec_name"] == "aac" and stream["profile"] == "LC"
        assert int(stream["sample_rate"]) == 44100 and stream["channels"] == row["processing"]["channels"]
        assert abs(float(data["format"]["duration"]) - row["duration_seconds"]) < 0.05
        pcm = subprocess.check_output(["ffmpeg", "-v", "error", "-xerror", "-i", str(path), "-map", "0:a:0", "-f", "s16le", "-acodec", "pcm_s16le", "-"])
        assert pcm and any(pcm)
        return hashlib.sha256(pcm).hexdigest()
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        assert len(set(pool.map(decode, rows))) == 500
    print("All 500 AAC-LC files decoded without errors, with distinct non-silent PCM.")
