#!/usr/bin/env python3
"""원본 보호, 선택/제외/복구 및 Full/Lite 산출물 회귀 테스트."""
import json
from pathlib import Path
import tempfile
import unittest

from package_full_music import selected_catalog, stage
from verify_build_resources import verify_music

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "VideoEditApp/BuiltInMusic"
ORIGINAL = json.loads((SOURCE / "catalog.json").read_text(encoding="utf-8"))
TRACKS = ORIGINAL["tracks"]
NAMES = [Path(track["file"]).name for track in TRACKS]


class FullMusicPackagingTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        # 공백이 있는 Mac Catalyst 경로도 처리할 수 있어야 합니다.
        self.output = self.root / "Example App.app/Contents/Resources/BuiltInMusic"
        self.selection = self.root / "FullMusicSelection.txt"

    def select(self, indexes):
        enabled = set(indexes)
        self.selection.write_text(
            "\n".join(name if index in enabled else "# " + name for index, name in enumerate(NAMES)) + "\n",
            encoding="utf-8",
        )

    def package(self, mode="full"):
        stage(SOURCE, self.selection, self.output, mode)

    def verify(self, indexes):
        expected = {**ORIGINAL, "tracks": [TRACKS[index] for index in indexes]}
        self.assertEqual(verify_music(self.output, expected), sum(TRACKS[index]["bytes"] for index in indexes))
        self.assertEqual({p.name for p in self.output.iterdir()}, {"catalog.json", "full_m4a"})

    def test_all_partial_reenable_empty_and_lite(self):
        self.select(range(100))
        self.package()
        self.verify(range(100))
        initial = (self.output / TRACKS[0]["file"]).stat().st_mtime_ns
        # 첫 곡을 유지하고 마지막 곡만 남겨 이전 빌드의 98곡이 제거되는지 확인합니다.
        self.select([0, 99])
        self.package()
        self.verify([0, 99])
        self.assertEqual((self.output / TRACKS[0]["file"]).stat().st_mtime_ns, initial)
        self.select([0, 4, 99])
        self.package()
        self.verify([0, 4, 99])
        self.select([])
        self.package()
        self.verify([])
        self.select([8])
        self.package()
        self.verify([8])
        # Lite는 설정 파일이 잘못되어 있어도 기존 독립 리소스에 영향을 주지 않습니다.
        self.selection.write_text("not_in_catalog.m4a", encoding="utf-8")
        self.package("lite")
        self.assertFalse(self.output.exists())
        self.assertEqual(verify_music(SOURCE, ORIGINAL), sum(row["bytes"] for row in TRACKS))

    def test_order_comments_and_invalid_entries(self):
        self.selection.write_text(f"  # 제외\n  {NAMES[99]}  \n\n{NAMES[0]}\n", encoding="utf-8-sig")
        self.assertEqual(selected_catalog(SOURCE, self.selection)["tracks"], [TRACKS[0], TRACKS[99]])
        self.package()
        self.verify([0, 99])
        for invalid in ("missing.m4a", "../" + NAMES[0], NAMES[0] + "\n" + NAMES[0]):
            self.selection.write_text(invalid, encoding="utf-8")
            with self.assertRaises(ValueError):
                self.package()
            self.verify([0, 99])

    def test_output_guard(self):
        self.select([])
        for destination in (SOURCE, SOURCE / "BuiltInMusic",
                            ROOT / "VideoEditApp/ResourcesLite/BuiltInMusic", self.root / "AnotherFolder"):
            with self.assertRaises(ValueError):
                stage(SOURCE, self.selection, destination, "lite")
        self.assertEqual(verify_music(SOURCE, ORIGINAL), sum(row["bytes"] for row in TRACKS))

    def test_default_selection_and_lite_originals(self):
        # 사용자가 선택을 바꾼 뒤에도 테스트가 고정 100곡을 강제하지 않습니다.
        document = selected_catalog(SOURCE, ROOT / "FullMusicSelection.txt")
        self.assertTrue(all(track in TRACKS for track in document["tracks"]))
        lite_root = ROOT / "VideoEditApp/ResourcesLite/BuiltInMusic"
        lite = json.loads((lite_root / "catalog.json").read_text(encoding="utf-8"))
        numbers = (101, 106, 116, 126, 136) if ORIGINAL.get("edition") == "original_studio_100" else (1, 5, 7, 11, 15)
        self.assertEqual([row["id"] for row in lite["tracks"]], [f"frame_original_bgm_v1_{i:02}" for i in numbers])
        verify_music(lite_root, lite)


if __name__ == "__main__":
    unittest.main()
