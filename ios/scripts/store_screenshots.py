#!/usr/bin/env python3
"""FRAME App Store screenshot capture on macOS/Xcode; no simulator or project data is erased."""
import argparse
import json
import os
import platform
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUNDLE = "com.wonjongseo.frame.screenshots"
SCENES = ("editor", "keyframes", "captions", "filters", "mosaic", "speed", "audio", "export", "layers", "tracking")
LANGUAGES = ("ko", "ja", "en", "de", "fr", "es", "zh-Hans")
# Each line is deliberately short. Claims describe the visible feature, not unverified results.
COPY = {
    "ko": ("나만의 영상\n자유롭게", "움직임을\n더 정교하게", "자동 자막\n쉽게 시작", "특별한 색감\n한 번에", "움직이는 얼굴\n자동 모자이크", "속도의 흐름을\n마음대로", "효과음으로\n생동감 있게", "선명한 작품\n4K 내보내기", "영상 위에\n또 다른 영상", "피사체 추적으로\n자연스러운 움직임"),
    "ja": ("思い出を\n自由に編集", "動きを\nもっと繊細に", "自動字幕を\nかんたんに", "映像に\n特別な色を", "動く顔に\n自動モザイク", "映像の速度を\n自由自在に", "効果音で\nもっと臨場感を", "鮮明な映像を\n4Kで書き出し", "映像を重ねて\n表現を広げる", "被写体追跡で\n自然な動きへ"),
    "en": ("Make every\nframe yours", "Fine-tune\nevery motion", "Auto captions\nmade easy", "Give your footage\na signature look", "Automatically\nblur faces", "Shape the flow\nof time", "Bring scenes\nto life with sound", "Export in\nstunning 4K", "Layer video.\nExpand your story.", "Track subjects\nwith precision"),
    "de": ("Dein Video.\nDeine Handschrift.", "Bewegung\npräzise gestalten", "Automatische Untertitel\neinfach starten", "Besondere Farben\nfür deine Videos", "Gesichter automatisch\nverpixeln", "Tempo frei\ngestalten", "Mehr Leben\nmit Soundeffekten", "Brillante Videos\nin 4K exportieren", "Videos kreativ\nkombinieren", "Motive gezielt\nverfolgen"),
    "fr": ("Créez des vidéos\nà votre image", "Affinez chaque\nmouvement", "Les sous-titres auto\nen toute simplicité", "Des couleurs\nqui vous ressemblent", "Floutez les visages\nautomatiquement", "Maîtrisez\nle rythme", "Donnez vie aux scènes\navec des sons", "Exportez vos vidéos\nen 4K", "Superposez\nvos vidéos", "Suivez vos sujets\navec précision"),
    "es": ("Crea videos\na tu manera", "Afina cada\nmovimiento", "Subtítulos automáticos\ncon facilidad", "Dale a tus videos\nun color único", "Difumina rostros\nautomáticamente", "Controla\nel ritmo", "Da vida a tus escenas\ncon efectos de sonido", "Exporta tus videos\nen 4K", "Combina videos\nen capas", "Sigue sujetos\ncon precisión"),
    "zh-Hans": ("自由剪辑\n每一帧", "精细掌控\n每一个动作", "自动字幕\n轻松开始", "赋予影片\n独特色彩", "自动为人脸\n添加马赛克", "自由控制\n画面节奏", "丰富音效\n让画面更生动", "清晰画质\n4K 导出", "多层视频\n创意叠加", "主体追踪\n精准运动"),
}
# Editable demo captions; these are illustrative text overlays, NOT invented speech-recognition output.
DEMO = {
    "ko": ("우리의 여행", ["여행의 시작", "한 컷씩 담는 순간", "잊지 못할 하루"], "배경 음악", "ko_KR"),
    "ja": ("私たちの旅", ["旅のはじまり", "一瞬ずつ残して", "忘れられない一日"], "BGM", "ja_JP"),
    "en": ("Our journey", ["The journey begins", "One moment at a time", "A day to remember"], "Background music", "en_US"),
    "de": ("Unsere Reise", ["Die Reise beginnt", "Ein Moment nach dem anderen", "Ein Tag voller Erinnerungen"], "Hintergrundmusik", "de_DE"),
    "fr": ("Notre voyage", ["Le voyage commence", "Un instant à la fois", "Une journée à retenir"], "Musique de fond", "fr_FR"),
    "es": ("Nuestro viaje", ["Comienza el viaje", "Un momento a la vez", "Un día para recordar"], "Música de fondo", "es_ES"),
    "zh-Hans": ("我们的旅程", ["旅程开始了", "记录每一刻", "难忘的一天"], "背景音乐", "zh_CN"),
}
FONT_CANDIDATES = {
    "ko": ["/System/Library/Fonts/AppleSDGothicNeo.ttc"],
    "ja": ["/System/Library/Fonts/ヒラギノ角ゴシック W6.ttc", "/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc"],
    "zh-Hans": ["/System/Library/Fonts/PingFang.ttc", "/System/Library/Fonts/STHeiti Medium.ttc", "/System/Library/Fonts/Supplemental/Songti.ttc"],
    "latin": ["/System/Library/Fonts/Supplemental/Arial Bold.ttf", "/System/Library/Fonts/Supplemental/Arial.ttf", "/System/Library/Fonts/HelveticaNeue.ttc"],
}

def run(*args, env=None, capture=False, check=True):
    result = subprocess.run([str(x) for x in args], env=env, text=True,
                            stdout=subprocess.PIPE if capture else None,
                            check=check)
    return result.stdout.strip() if capture else None

def sim(*args, **kwargs):
    return run("xcrun", "simctl", *args, **kwargs)

def png_size(path):
    with path.open("rb") as stream:
        header = stream.read(24)
    if len(header) != 24 or header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
        raise ValueError(f"Invalid PNG: {path}")
    return struct.unpack(">II", header[16:24])

def font_for(language, override=None):
    if override:
        return override
    for candidate in FONT_CANDIDATES.get(language, FONT_CANDIDATES["latin"]):
        if Path(candidate).is_file():
            return candidate
    raise ValueError(f"No marketing font found for {language}; specify --font or use --raw-only.")

def decorate(raw, output, headline, font_path, brand_font_path, ordinal):
    """Non-destructive marketing layout; native pixel size, full authentic UI, no synthetic controls."""
    from PIL import Image, ImageDraw, ImageFont
    with Image.open(raw) as source:
        source.load()
        width, height = source.size
        if width >= height:
            raise ValueError("Portrait capture expected; rotate the simulator to portrait.")
        # Soft, restrained purple gradient to complement FRAME rather than obscure the actual UI.
        gradient = Image.new("RGB", (8, 256))
        for y in range(256):
            t = y / 255
            color = tuple(round(a * (1-t) + b*t) for a,b in zip((35, 24, 56), (10, 10, 18)))
            for x in range(8):
                gradient.putpixel((x, y), color)
        design = gradient.resize((width, height))
        draw = ImageDraw.Draw(design)
        brand = ImageFont.truetype(brand_font_path, max(18, round(width * 0.034)))
        draw.text((width*0.075,height*0.036), "FRAME", font=brand, fill="#D1B6FF")
        index = f"{ordinal:02d}"
        draw.text((width*0.925,height*0.036), index, font=brand, fill="#D1B6FF", anchor="ra")
        size = round(min(width * 0.085, height * 0.058))
        lines = headline.splitlines()
        while size >= 12:
            font = ImageFont.truetype(font_path, size)
            bounds = [draw.textbbox((0,0), line, font=font) for line in lines]
            line_h = max(b[3] - b[1] for b in bounds)
            gap = round(size * 0.15)
            if max(b[2]-b[0] for b in bounds) <= width * .86 and line_h * len(lines) + gap * (len(lines)-1) <= height * .14:
                break
            size -= 2
        else:
            raise ValueError(f"Headline cannot fit: {headline}")
        y = round(height * .082)
        for line, b in zip(lines, bounds):
            draw.text(((width-(b[2]-b[0]))/2-b[0], y-b[1]), line, fill="white", font=font)
            y += line_h + gap
        top = round(height * .245)
        scale = min((width*.92)/width, (height*.725)/height)
        sw, sh = round(width*scale), round(height*scale)
        x = (width-sw)//2
        if top+sh > height:
            raise ValueError("Layout overflow.")
        # No cropping or masks cover the app UI. The border stays outside the captured pixels.
        border = max(2, round(width * .003))
        draw.rectangle((x-border,top-border,x+sw+border-1,top+sh+border-1), fill="#7056A8")
        design.paste(source.convert("RGB").resize((sw,sh), Image.Resampling.LANCZOS), (x,top))
        design.save(output, "PNG", optimize=True)

def parse_set(value, allowed):
    items = [x.strip() for x in value.split(",") if x.strip()]
    if not items or len(set(items)) != len(items) or any(x not in allowed for x in items):
        raise argparse.ArgumentTypeError(f"Expected unique comma-separated values from {', '.join(allowed)}")
    return items

def choose_device(family, explicit):
    devices = json.loads(sim("list", "devices", "available", "-j", capture=True))["devices"]
    candidates = [d for runtime,group in sorted(devices.items(), reverse=True) if "iOS" in runtime
                  for d in group if d.get("isAvailable", True) and d["name"].startswith(family)]
    if explicit:
        for runtime,group in devices.items():
            for d in group:
                if d["udid"].lower() == explicit.lower() and d.get("isAvailable", True) and "iOS" in runtime:
                    return d
        raise ValueError(f"Simulator not available: {explicit}")
    if not candidates:
        raise ValueError(f"No {family} simulator installed. Install one in Xcode or specify --device.")
    # Favor large-screen device families; final native dimensions are recorded, never asserted.
    return next((d for d in candidates if "Pro Max" in d["name"] or "13-inch" in d["name"]), candidates[0])

def wait_ready(status, scene, timeout):
    limit = time.monotonic() + timeout
    while time.monotonic() < limit:
        if status.is_file():
            message = status.read_text(encoding="utf-8").strip()
            if message == f"READY {scene}":
                return
            if message.startswith("ERROR "):
                raise RuntimeError(message[6:])
            if message:
                raise RuntimeError(f"Unexpected status: {message}")
        time.sleep(.25)
    raise TimeoutError(f"{scene}: app did not signal readiness within {timeout}s. No screenshot was accepted.")

def stage(source, directory, stem):
    source = Path(source).expanduser().resolve(strict=True)
    if not source.is_file():
        raise ValueError(f"Not a file: {source}")
    suffix = source.suffix.lower()
    if not suffix or len(suffix) > 8:
        raise ValueError(f"Invalid media extension: {source}")
    destination = directory / (stem + suffix)
    # Copy to app sandbox; never move or modify the original.
    shutil.copy2(source, destination)
    return destination.name

def capture(args):
    if platform.system() != "Darwin":
        raise RuntimeError("Actual screenshots require macOS, Xcode, and an iOS Simulator.")
    for command in ("xcodebuild", "xcrun"):
        if not shutil.which(command):
            raise RuntimeError(f"Missing {command}. Install Xcode.")
    if not args.raw_only:
        import PIL  # noqa: F401 - fail before building if unavailable
        fonts = {lang: font_for(lang, args.font) for lang in args.languages}
        brand_font = font_for("en", args.font)
    for src in args.video + [x for x in (args.face_video,args.speech_video,args.audio) if x]:
        if not Path(src).expanduser().is_file():
            raise ValueError(f"Media does not exist: {src}")
    if not 1 <= len(args.video) <= 3:
        raise ValueError("Specify one to three --video paths (at least 3 seconds each).")
    out = Path(args.output).expanduser().resolve()
    out.mkdir(parents=True, exist_ok=False)
    device = choose_device(args.family, args.device)
    udid = device["udid"]
    print(f"Using {device['name']} ({udid})", flush=True)
    if device.get("state") != "Booted":
        sim("boot", udid)
    sim("bootstatus", udid, "-b")
    records = []
    failures = []
    with tempfile.TemporaryDirectory(prefix="frame-store-build-") as derived:
        run("xcodebuild", "-project", ROOT/"VideoEditApp.xcodeproj", "-scheme", "VideoEditApp",
            "-configuration", "Debug", "-destination", f"platform=iOS Simulator,id={udid}",
            "-derivedDataPath", derived, "CODE_SIGNING_ALLOWED=NO",
            f"PRODUCT_BUNDLE_IDENTIFIER={BUNDLE}", "build")
        app = Path(derived)/"Build/Products/Debug-iphonesimulator/VideoEditApp.app"
        with (app/"Info.plist").open("rb") as file:
            if plistlib.load(file)["CFBundleIdentifier"] != BUNDLE:
                raise RuntimeError("Refusing to install normal FRAME bundle.")
        sim("install", udid, app)
        data = Path(sim("get_app_container", udid, BUNDLE, "data", capture=True))
        session_root = data/"Documents"/"FrameStoreScreenshots"
        session_root.mkdir(parents=True, exist_ok=True)
        sim("status_bar", udid, "override", "--time", "9:41", "--dataNetwork", "wifi",
            "--wifiMode", "active", "--wifiBars", "3", "--cellularMode", "active",
            "--cellularBars", "4", "--batteryState", "unplugged", "--batteryLevel", "100")
        try:
            for lang in args.languages:
                locale = out/lang
                raw_dir = locale/"raw"; raw_dir.mkdir(parents=True)
                promo_dir = locale/"store"
                if not args.raw_only:
                    promo_dir.mkdir()
                for scene in args.screens:
                    ordinal = SCENES.index(scene)+1
                    basename = f"{ordinal:02d}-{scene}.png"
                    session_id = str(uuid.uuid4()).upper()
                    session = session_root/session_id
                    session.mkdir()
                    raw = raw_dir/basename
                    try:
                        video_names = [stage(source, session, f"video-{i}") for i,source in enumerate(args.video)]
                        face = stage(args.face_video, session, "face") if args.face_video else None
                        speech = stage(args.speech_video, session, "speech") if args.speech_video and scene == "captions" else None
                        audio = stage(args.audio, session, "audio") if args.audio else None
                        name, captions, audio_label, system_locale = DEMO[lang]
                        (session/"manifest.json").write_text(json.dumps(
                            {"videos":video_names, "faceVideo":face, "speechVideo":speech, "audio":audio,
                             "name":name, "captions":captions, "audioLabel":audio_label}, ensure_ascii=False), encoding="utf-8")
                        env = dict(os.environ, SIMCTL_CHILD_FRAME_SCREENSHOT_SESSION=session_id,
                                   SIMCTL_CHILD_FRAME_SCREENSHOT_SCENE=scene,
                                   SIMCTL_CHILD_FRAME_SCREENSHOT_LANGUAGE=lang,
                                   SIMCTL_CHILD_FRAME_SCREENSHOT_SPEECH_LANGUAGE=args.speech_language or "",
                                   SIMCTL_CHILD_FRAME_DISABLE_ADS="1")
                        sim("terminate", udid, BUNDLE, check=False)
                        sim("launch", udid, BUNDLE,
                            "-AppleLanguages", f"({lang})", "-AppleLocale", system_locale,
                            "-frame.appLanguage", lang, "-frame.tutorial.autoIntro.v1","NO",
                            "-frame.tutorial.tips.v1","NO", "-frame.tutorial.highlights.v1","NO",
                            "-editor.waveformDisplayEnabled","YES", env=env)
                        print(f"Capturing {lang}/{scene} ...", flush=True)
                        wait_ready(session/"status.txt", scene, args.timeout)
                        time.sleep(args.settle)
                        sim("io", udid, "screenshot", raw)
                        size = png_size(raw)
                        if size[0] >= size[1]:
                            raise ValueError("Simulator is not in portrait orientation.")
                        promo = None
                        if not args.raw_only:
                            promo = promo_dir/basename
                            decorate(raw, promo, COPY[lang][ordinal-1], fonts[lang], brand_font, ordinal)
                            if png_size(promo) != size:
                                raise ValueError("Marketing PNG dimensions differ from authentic capture.")
                        records.append({"language":lang,"scene":scene,"raw":str(raw.relative_to(out)),
                                        "store":str(promo.relative_to(out)) if promo else None,
                                        "width":size[0],"height":size[1]})
                    except Exception as error:
                        # Failed routes never masquerade as successful store images.
                        if raw.exists():
                            raw.unlink()
                        promo_path = promo_dir/basename
                        if promo_path.exists():
                            promo_path.unlink()
                        failures.append({"language":lang,"scene":scene,"error":str(error)})
                        print(f"FAILED {lang}/{scene}: {error}",file=sys.stderr,flush=True)
                    finally:
                        sim("terminate", udid, BUNDLE, check=False)
                        # Remove ONLY this newly allocated screenshot workspace.
                        shutil.rmtree(session)
        finally:
            sim("status_bar", udid, "clear", check=False)
    report = {"device":device["name"],"udid":udid,"captures":records,"failures":failures,
              "review_required":True,
              "notes":"Check every actual UI and media permission; App Store submission is manual."}
    (out/"capture-report.json").write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding="utf-8")
    print(f"Saved {len(records)} captures, {len(failures)} failures to {out}")
    return 1 if failures else 0

def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--video", action="append", required=True, help="Local rights-cleared clip; repeat up to three times.")
    parser.add_argument("--face-video", help="Optional 3+ second clip of a clearly visible face for mosaic/tracking.")
    parser.add_argument("--speech-video", help="Optional clip of clearly audible speech for genuine caption recognition.")
    parser.add_argument("--speech-language", help="Recognition locale (e.g. en-US); omit to capture the language selection screen.")
    parser.add_argument("--audio", help="Optional rights-cleared audio track for a visible waveform.")
    parser.add_argument("--output", required=True, help="New output directory (must not exist).")
    parser.add_argument("--family", choices=("iPhone","iPad"), default="iPhone")
    parser.add_argument("--device", help="Exact simulator UDID; overrides --family.")
    parser.add_argument("--languages", type=lambda x:parse_set(x,LANGUAGES), default=list(LANGUAGES))
    parser.add_argument("--screens", type=lambda x:parse_set(x,SCENES), default=list(SCENES))
    parser.add_argument("--raw-only", action="store_true", help="Skip marketing layout and Pillow dependency.")
    parser.add_argument("--font", help="Override marketing font (must cover all selected scripts).")
    parser.add_argument("--timeout", type=int, default=420, help="Per-screen readiness timeout in seconds.")
    parser.add_argument("--settle", type=float, default=3, help="Extra seconds for UI transitions/thumbnails after readiness.")
    args = parser.parse_args(argv)
    if args.timeout < 1 or not 0 <= args.settle <= 30:
        parser.error("timeout must be positive and settle must be between 0 and 30 seconds.")
    try:
        return capture(args)
    except Exception as error:
        print(f"FRAME screenshot capture: {error}", file=sys.stderr)
        return 1

if __name__ == "__main__":
    sys.exit(main())
