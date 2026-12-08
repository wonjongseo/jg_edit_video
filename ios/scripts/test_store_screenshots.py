#!/usr/bin/env python3
"""Host-side validation of store capture orchestration and image layout, no fake app screenshots."""
import argparse
import json
import plistlib
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import store_screenshots as shot

class StoreScreenshotTests(unittest.TestCase):
    def test_localized_copy_complete(self):
        self.assertEqual(set(shot.COPY), set(shot.LANGUAGES))
        self.assertEqual(set(shot.DEMO), set(shot.LANGUAGES))
        for lang in shot.LANGUAGES:
            self.assertEqual(len(shot.COPY[lang]), len(shot.SCENES))
            self.assertTrue(all(title.count("\n") == 1 for title in shot.COPY[lang]))
            self.assertEqual(len(shot.DEMO[lang][1]), 3)
        with self.assertRaises(argparse.ArgumentTypeError):
            shot.parse_set("editor,editor", shot.SCENES)
        with self.assertRaises(argparse.ArgumentTypeError):
            shot.parse_set("not-a-screen", shot.SCENES)

    def test_readiness_not_reused(self):
        with tempfile.TemporaryDirectory() as temp:
            status = Path(temp) / "status.txt"
            status.write_text("READY editor")
            shot.wait_ready(status, "editor", 1)
            with self.assertRaisesRegex(RuntimeError, "Unexpected status"):
                shot.wait_ready(status, "filters", 1)
            status.write_text("ERROR no faces")
            with self.assertRaisesRegex(RuntimeError, "no faces"):
                shot.wait_ready(status, "mosaic", 1)
            status.unlink()
            with self.assertRaises(TimeoutError):
                shot.wait_ready(status, "editor", 0)

    def test_stage_preserves_source(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source = root / "sample.MOV"
            source.write_bytes(b"media fixture")
            output = root / "sandbox"; output.mkdir()
            name = shot.stage(source, output, "video-0")
            self.assertEqual(name, "video-0.mov")
            self.assertEqual(source.read_bytes(), (output/name).read_bytes())

    def test_all_marketing_designs_preserve_pixels_and_size(self):
        try:
            from PIL import Image
        except ImportError:
            self.skipTest("Optional Pillow unavailable")
        fallback = Path("/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc")
        if fallback.is_file():
            fonts = {lang:str(fallback) for lang in shot.LANGUAGES}
        else:
            try:
                fonts = {lang:shot.font_for(lang) for lang in shot.LANGUAGES}
            except ValueError as error:
                self.skipTest(str(error))
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            # Intentionally not an app UI: synthetic flat color is a layout test input only.
            raw = root/"raw.png"
            output = root/"marketing.png"
            for size in [(440,956),(820,1180)]:
                Image.new("RGB",size,(23,128,174)).save(raw)
                original = raw.read_bytes()
                for lang in shot.LANGUAGES:
                    for index, title in enumerate(shot.COPY[lang], 1):
                        shot.decorate(raw,output,title,fonts[lang],fonts["en"],index)
                        self.assertEqual(shot.png_size(output),size)
                        with Image.open(output) as image:
                            self.assertEqual(image.getpixel((size[0]//2,size[1]//2)),(23,128,174))
                        self.assertEqual(raw.read_bytes(),original)

    def test_mocked_capture_route_failure_and_cleanup(self):
        try:
            from PIL import Image
        except ImportError:
            self.skipTest("Optional Pillow unavailable")
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp); data = root/"sim-data"; data.mkdir()
            session_root = data/"Documents"/"FrameStoreScreenshots"
            user_file = root/"existing-project"; user_file.write_bytes(b"keep")
            video = root/"input.mov"; video.write_bytes(b"test-only")
            out = root/"output"
            calls = []
            def fake_run(*args, **kwargs):
                if args[0] == "xcodebuild":
                    derived = Path(args[args.index("-derivedDataPath")+1])
                    app = derived/"Build/Products/Debug-iphonesimulator/VideoEditApp.app"
                    app.mkdir(parents=True)
                    with (app/"Info.plist").open("wb") as file:
                        plistlib.dump({"CFBundleIdentifier":shot.BUNDLE},file)
                return None
            def fake_sim(*args, **kwargs):
                calls.append(args)
                if args[0] == "list":
                    return json.dumps({"devices":{"iOS-26":[{"udid":"test","name":"iPhone Pro Max","state":"Booted","isAvailable":True}]}})
                if args[0] == "get_app_container": return str(data)
                if args[0] == "launch":
                    env = kwargs["env"]
                    route = env["SIMCTL_CHILD_FRAME_SCREENSHOT_SCENE"]
                    session = session_root / env["SIMCTL_CHILD_FRAME_SCREENSHOT_SESSION"]
                    self.assertEqual(args[2],shot.BUNDLE)
                    self.assertTrue((session/"manifest.json").exists())
                    (session/"status.txt").write_text("ERROR no face" if route=="mosaic" else "READY "+route)
                if args[:3] == ("io","test","screenshot"):
                    Image.new("RGB",(220,480)).save(args[3])
                return None
            args = argparse.Namespace(video=[str(video)],face_video=None,speech_video=None,speech_language=None,
                audio=None,output=str(out),family="iPhone",device=None,languages=["ko"],screens=["editor","mosaic"],
                raw_only=True,font=None,timeout=2,settle=0)
            with (patch.object(shot.platform,"system",return_value="Darwin"),
                  patch.object(shot.shutil,"which",return_value="/x"),
                  patch.object(shot,"run",side_effect=fake_run),
                  patch.object(shot,"sim",side_effect=fake_sim)):
                self.assertEqual(shot.capture(args),1)
            report = json.loads((out/"capture-report.json").read_text())
            self.assertEqual([x["scene"] for x in report["captures"]],["editor"])
            self.assertEqual([x["scene"] for x in report["failures"]],["mosaic"])
            self.assertFalse((out/"ko/raw/05-mosaic.png").exists())
            self.assertEqual(list(session_root.iterdir()),[])
            self.assertEqual(user_file.read_bytes(),b"keep")
            self.assertEqual(video.read_bytes(),b"test-only")
            self.assertIn(("status_bar","test","clear"),calls)

if __name__ == "__main__":
    unittest.main()
