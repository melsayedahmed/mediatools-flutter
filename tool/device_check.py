"""Run every tool on a phone or emulator and judge the results here with FFmpeg.

    python tool/device_check.py [--only name,name] [--keep]

Needs: adb on PATH (or ANDROID_HOME), ffmpeg and ffprobe, and both debug APKs:

    cd android && ./gradlew :app:assembleDebug :app:assembleDebugAndroidTest

Clips are made with FFmpeg, so nobody's files are involved.
"""
import argparse
import json
import math
import os
import shutil
import struct
import subprocess
import sys
import time
import wave
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).parent.parent
WORK = ROOT / ".check"
IN, OUT = WORK / "in", WORK / "out"
APP = "app.mediatools.mobile"
LOT = 8
ADB = shutil.which("adb") or str(Path(os.environ["ANDROID_HOME"]) / "platform-tools/adb.exe")


def sh(*args, check=True, **kw):
    r = subprocess.run([str(a) for a in args], capture_output=True, **kw)
    if check and r.returncode:
        raise RuntimeError(f"{args}\n{r.stdout.decode(errors='replace')[-1500:]}\n{r.stderr.decode(errors='replace')[-1500:]}")
    return r.stdout


def adb(*args, **kw):
    return sh(ADB, *args, **kw)


# ── Clips ────────────────────────────────────────────────────────────────

def ff(name, *args):
    if not (IN / name).exists():
        sh("ffmpeg", "-v", "error", "-y", *args, IN / name)


def fixtures():
    IN.mkdir(parents=True, exist_ok=True)
    x264 = ["-c:v", "libx264", "-preset", "veryfast", "-pix_fmt", "yuv420p"]
    ff("a.mp4", "-f", "lavfi", "-i", "testsrc2=s=1280x720:r=30:d=8", "-f", "lavfi", "-i", "sine=440:r=44100:d=8", *x264, "-b:v", "6M", "-g", "60", "-c:a", "aac", "-ac", "2", "-b:a", "128k")
    ff("b.mp4", "-f", "lavfi", "-i", "smptebars=s=640x360:r=25:d=3", "-f", "lavfi", "-i", "sine=880:r=48000:d=3", *x264, "-c:a", "aac", "-ac", "1")
    ff("silent.mp4", "-f", "lavfi", "-i", "testsrc=s=480x854:r=30:d=3", *x264)
    # Four colours, one per corner, so turning and cropping can be read from the picture.
    quad = "color=red:s=640x360:r=30:d=3[a];color=lime:s=640x360:r=30:d=3[b];color=blue:s=640x360:r=30:d=3[c];color=yellow:s=640x360:r=30:d=3[d];[a][b]hstack[t];[c][d]hstack[u];[t][u]vstack"
    ff("quad.mp4", "-filter_complex", quad, *x264, "-t", "3")
    if not (IN / "turned.mp4").exists():
        sh("ffmpeg", "-v", "error", "-y", "-display_rotation", "90", "-i", IN / "quad.mp4", "-c", "copy", IN / "turned.mp4")
    ff("v.webm", "-f", "lavfi", "-i", "testsrc2=s=640x360:r=30:d=3", "-f", "lavfi", "-i", "sine=440:r=48000:d=3", "-c:v", "libvpx-vp9", "-deadline", "realtime", "-cpu-used", "8", "-b:v", "1M", "-c:a", "libopus")
    ff("old.avi", "-f", "lavfi", "-i", "testsrc2=s=640x480:r=25:d=3", "-f", "lavfi", "-i", "sine=440:r=44100:d=3", "-c:v", "mpeg4", "-q:v", "4", "-c:a", "libmp3lame")
    ff("k.mkv", "-f", "lavfi", "-i", "testsrc2=s=640x360:r=30:d=3", "-f", "lavfi", "-i", "sine=440:r=44100:d=3", *x264, "-c:a", "libmp3lame")
    ff("p.3gp", "-f", "lavfi", "-i", "testsrc2=s=352x288:r=15:d=3", "-f", "lavfi", "-i", "sine=440:r=8000:d=3", "-c:v", "h263", "-c:a", "aac", "-ar", "16000", "-ac", "1")
    ff("hdr.mp4", "-f", "lavfi", "-i", "testsrc2=s=640x360:r=30:d=2", "-c:v", "libx265", "-preset", "ultrafast", "-pix_fmt", "yuv420p10le", "-tag:v", "hvc1", "-x265-params", "log-level=error:colorprim=bt2020:transfer=arib-std-b67:colormatrix=bt2020nc", "-color_primaries", "bt2020", "-color_trc", "arib-std-b67", "-colorspace", "bt2020nc")
    ff("song.mp3", "-f", "lavfi", "-i", "sine=440:r=44100:d=5", "-ac", "2", "-c:a", "libmp3lame", "-b:a", "192k")
    ff("song.flac", "-f", "lavfi", "-i", "sine=440:r=48000:d=5", "-ac", "2", "-sample_fmt", "s32", "-bits_per_raw_sample", "24")
    ff("song.wav", "-f", "lavfi", "-i", "sine=440:r=44100:d=5", "-ac", "2", "-c:a", "pcm_s16le")
    ff("song.ogg", "-f", "lavfi", "-i", "sine=440:r=44100:d=5", "-ac", "2", "-c:a", "libvorbis")
    ff("song.opus", "-f", "lavfi", "-i", "sine=440:r=48000:d=5", "-c:a", "libopus")
    ff("noise.mp4", "-f", "lavfi", "-i", "nullsrc=s=640x640:r=30:d=6,geq=random(1)*255:128:128", *x264, "-b:v", "20M")
    ff("anim.gif", "-f", "lavfi", "-i", "testsrc=s=300x200:r=10:d=2")
    if not (IN / "photo.jpg").exists():
        im = Image.new("RGB", (1200, 800), "red")
        im.paste("blue", (600, 0, 1200, 800))
        exif = im.getexif()
        exif[0x112] = 6  # held upright: has to be turned 90° right
        im.save(IN / "photo.jpg", exif=exif, quality=92)
        im = Image.new("RGBA", (600, 300), (0, 0, 0, 0))
        im.paste((0, 200, 0, 255), (150, 75, 450, 225))
        im.save(IN / "clear.png")
        rng = np.random.default_rng(1)
        Image.fromarray(rng.integers(0, 255, (900, 900, 3), dtype=np.uint8)).save(IN / "busy.png")
    if not (IN / "noisy.wav").exists():
        # Speech-like: a voice pitch with harmonics, on and off, with hiss all the way through.
        rate = 48000
        t = np.arange(rate * 8) / rate
        voice = sum(np.sin(2 * np.pi * 150 * k * t) / k for k in range(1, 12)) * (np.sin(2 * np.pi * 0.8 * t) > 0) * 0.14
        hiss = np.random.default_rng(2).normal(0, 0.02, t.size)
        for name, data in (("noisy.wav", voice + hiss), ("voice.wav", voice)):
            with wave.open(str(IN / name), "wb") as w:
                w.setparams((1, 2, rate, 0, "NONE", ""))
                w.writeframes((np.clip(data, -1, 1) * 32767).astype("<i2").tobytes())
        with wave.open(str(IN / "quiet.wav"), "wb") as w:
            w.setparams((1, 2, rate, 0, "NONE", ""))
            w.writeframes((voice * 0.1 * 32767).astype("<i2").tobytes())
    if not (IN / "broken.mp4").exists():
        (IN / "broken.mp4").write_bytes((IN / "a.mp4").read_bytes()[:200_000])
        (IN / "fake.mp4").write_bytes(b"This is only text, whatever its name says." * 200)


# ── Looking at results ───────────────────────────────────────────────────

def probe(path):
    d = json.loads(sh("ffprobe", "-v", "error", "-show_format", "-show_streams", "-of", "json", path))
    v = next((s for s in d["streams"] if s["codec_type"] == "video"), None)
    a = next((s for s in d["streams"] if s["codec_type"] == "audio"), None)
    turn = next((x["rotation"] for x in (v or {}).get("side_data_list", []) if "rotation" in x), 0)
    w, h = (v["width"], v["height"]) if v else (0, 0)
    if turn % 180:
        w, h = h, w
    return {"d": float(d["format"].get("duration", 0)), "v": v and v["codec_name"], "a": a and a["codec_name"], "w": w, "h": h, "rate": a and int(a["sample_rate"]), "ch": a and a["channels"],
            "kbps": float(d["format"].get("bit_rate", 0)) / 1000, "fmt": d["format"]["format_name"], "fps": v and eval(v["avg_frame_rate"].replace("/0", "/1")), "size": path.stat().st_size, "adur": a and float(a.get("duration", 0) or 0)}


def pixel(path, x, y, at=0.5):
    """Colour at a share of the width and height."""
    moment = [] if Path(path).suffix in (".jpg", ".png") else ["-ss", at]
    raw = sh("ffmpeg", "-v", "error", *moment, "-i", path, "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", "rgb24", "-")
    p = probe(path)
    im = np.frombuffer(raw, np.uint8).reshape(p["h"], p["w"], 3)
    return tuple(int(c) for c in im[min(p["h"] - 1, int(p["h"] * y)), min(p["w"] - 1, int(p["w"] * x))])


def colour(c):
    names = {"red": (255, 0, 0), "lime": (0, 255, 0), "blue": (0, 0, 255), "yellow": (255, 255, 0), "black": (0, 0, 0), "white": (255, 255, 255)}
    name, ref = min(names.items(), key=lambda kv: math.dist(kv[1], c))
    return name if math.dist(ref, c) < 90 else str(c)


def corners(path):
    return [colour(pixel(path, x, y)) for x, y in ((.1, .1), (.9, .1), (.1, .9), (.9, .9))]


def sound(path, rate=48000):
    return np.frombuffer(sh("ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-ac", "1", "-ar", rate, "-"), np.float32)


def pitch(path):
    x = sound(path)
    x = x[len(x) // 4: len(x) * 3 // 4]
    return float(np.argmax(np.abs(np.fft.rfft(x * np.hanning(len(x))))) * 48000 / len(x))


def lufs(path):
    err = subprocess.run(["ffmpeg", "-hide_banner", "-i", str(path), "-af", "ebur128", "-f", "null", "-"], capture_output=True).stderr.decode(errors="replace")
    return float(err.rsplit("I:", 1)[1].split("LUFS")[0])


def webp(path):
    b = path.read_bytes()
    assert b[:4] == b"RIFF" and b[8:12] == b"WEBP" and struct.unpack("<I", b[4:8])[0] == len(b) - 8, "bad RIFF"
    im = Image.open(path)
    n = getattr(im, "n_frames", 1)
    ms = 0
    frames = []
    for i in range(n):
        im.seek(i)
        im.load()
        ms += im.info.get("duration", 0)
        frames.append(np.array(im.convert("RGBA")))
    return {"size": len(b), "w": im.width, "h": im.height, "n": n, "ms": ms, "frames": frames}


def near(a, b, by):
    assert abs(a - b) <= by, f"{a} is not {b} ± {by}"


def same(a, b):
    assert a == b, f"{a} is not {b}"


def video(path, w, h, d, v="h264", a="aac", by=0.12):
    p = probe(path)
    same((p["w"], p["h"], p["v"], p["a"]), (w, h, v, a))
    near(p["d"], d, by)
    # Decodes to the end without complaint.
    err = subprocess.run(["ffmpeg", "-v", "error", "-i", str(path), "-fps_mode", "passthrough", "-enc_time_base", "demux", "-f", "null", "-"], capture_output=True).stderr.decode(errors="replace")
    assert not err.strip(), f"decoding: {err[:300]}"
    return p


# ── Cases ────────────────────────────────────────────────────────────────

EDIT = {"trim": False, "cut": False, "crop": False, "rotate": False, "resize": False, "changeSpeed": False, "mute": False, "format": "original"}
AUDIO = {"bitrate": "192", "sampleRate": "original", "channels": "original"}
CONVERT = {"resolution": "original", "fps": "original", "quality": "balanced"}
STICKER = {"framing": "whole", "shape": "rounded", "start": 0, "duration": 3, "sound": True}
CASES = []


def case(name, tool, inputs, options=None, error=None):
    def add(check):
        CASES.append({"name": name, "tool": tool, "inputs": inputs.split(), "options": options or {}, "error": error, "check": check})
        return check
    return add if error is None else CASES.append({"name": name, "tool": tool, "inputs": inputs.split(), "options": options or {}, "error": error, "check": None})


def cases():
    e = lambda **k: {**EDIT, **k}
    case("trim", "video-editor", "a.mp4", e(trim=True, trimStart=2.5, trimEnd=5, precision="precise"))(lambda p, r: video(p, 1280, 720, 2.5))
    case("trim-fast", "video-editor", "a.mp4", e(trim=True, trimStart=2.5, trimEnd=5, precision="fast"))(lambda p, r: video(p, 1280, 720, 3.0))
    case("cut", "video-editor", "a.mp4", e(cut=True, cutStart=2, cutEnd=4))(lambda p, r: video(p, 1280, 720, 6))
    case("mute", "video-editor", "a.mp4", e(mute=True, silentTrack=False))(lambda p, r: video(p, 1280, 720, 8, a=None))

    @case("mute-track", "video-editor", "a.mp4", e(mute=True, silentTrack=True, trim=True, trimStart=0, trimEnd=2, precision="precise"))
    def _(p, r):
        video(p, 1280, 720, 2)
        assert np.abs(sound(p)).max() < 0.001, "not silent"

    @case("join", "video-editor", "a.mp4 b.mp4 silent.mp4", e())
    def _(p, r):
        video(p, 1280, 720, 14, by=0.25)
        near(probe(p)["adur"], 14, 0.3)

    @case("join-cut", "video-editor", "b.mp4 a.mp4", e(cut=True, cutStart=2, cutEnd=5, mute=False))
    def _(p, r):
        video(p, 640, 360, 8, by=0.25)

    @case("join-no-sound", "video-editor", "silent.mp4 quad.mp4", e())
    def _(p, r):
        video(p, 480, 854, 6, a=None, by=0.25)

    case("crop", "video-editor", "quad.mp4", e(crop=True, aspect="1:1", anchor="start"))(lambda p, r: (video(p, 720, 720, 3, a=None), same(corners(p), ["red", "lime", "blue", "yellow"])))

    @case("crop-custom", "video-editor", "quad.mp4", e(crop=True, aspect="custom", cropX=660, cropY=380, cropWidth=400, cropHeight=300))
    def _(p, r):
        video(p, 400, 300, 3, a=None)
        same(corners(p), ["yellow"] * 4)

    case("turn-right", "video-editor", "quad.mp4", e(rotate=True, rotation="90"))(lambda p, r: (video(p, 720, 1280, 3, a=None), same(corners(p), ["blue", "red", "yellow", "lime"])))
    case("turn-left", "video-editor", "quad.mp4", e(rotate=True, rotation="270"))(lambda p, r: (video(p, 720, 1280, 3, a=None), same(corners(p), ["lime", "yellow", "red", "blue"])))
    case("turn-over", "video-editor", "quad.mp4", e(rotate=True, rotation="180"))(lambda p, r: same(corners(p), ["yellow", "blue", "lime", "red"]))
    case("flip-h", "video-editor", "quad.mp4", e(rotate=True, rotation="flipH"))(lambda p, r: same(corners(p), ["lime", "red", "yellow", "blue"]))
    case("flip-v", "video-editor", "quad.mp4", e(rotate=True, rotation="flipV"))(lambda p, r: same(corners(p), ["blue", "yellow", "red", "lime"]))
    # The phone's own "held sideways" note has to be honoured before cropping.
    case("turned-crop", "video-editor", "turned.mp4", e(crop=True, aspect="1:1", anchor="start"))(lambda p, r: (video(p, 720, 720, 3, a=None), same(corners(p)[:2], ["lime", "yellow"])))

    box = {"target": "portrait", "fit": "contain", "resize": True}
    case("box-black", "video-editor", "quad.mp4", e(**box, background="black"))(lambda p, r: (video(p, 1080, 1920, 3, a=None), same([colour(pixel(p, .5, .05)), colour(pixel(p, .1, .4)), colour(pixel(p, .9, .6))], ["black", "red", "yellow"])))
    case("box-white", "video-editor", "quad.mp4", e(**box, background="white"))(lambda p, r: same(colour(pixel(p, .5, .05)), "white"))

    @case("box-blur", "video-editor", "quad.mp4", e(**box, background="blur"))
    def _(p, r):
        video(p, 1080, 1920, 3, a=None)
        same([colour(pixel(p, .1, .4)), colour(pixel(p, .1, .05)), colour(pixel(p, .9, .95))], ["red", "red", "yellow"])
        # Soft in the middle, where the original has a hard edge.
        mid = pixel(p, .5, .05)
        assert 60 < mid[0] < 210 and 60 < mid[1] < 210, f"not blurred: {mid}"

    case("box-cover", "video-editor", "quad.mp4", e(resize=True, target="square", fit="cover", background="black"))(lambda p, r: (video(p, 1080, 1080, 3, a=None), same(corners(p), ["red", "lime", "blue", "yellow"])))
    case("resize", "video-editor", "a.mp4", e(resize=True, target="480p"))(lambda p, r: video(p, 854, 480, 8))

    @case("faster", "video-editor", "a.mp4", e(changeSpeed=True, speed=2, keepPitch=True))
    def _(p, r):
        video(p, 1280, 720, 4, by=0.2)
        near(pitch(p), 440, 12)

    @case("slower-deep", "video-editor", "a.mp4", e(changeSpeed=True, speed=0.5, keepPitch=False, trim=True, trimStart=0, trimEnd=2, precision="precise"))
    def _(p, r):
        video(p, 1280, 720, 4, by=0.2)
        near(pitch(p), 220, 8)

    @case("everything", "video-editor", "quad.mp4 b.mp4", e(trim=True, trimStart=1, trimEnd=5, precision="precise", cut=True, cutStart=2, cutEnd=3, crop=True, aspect="1:1", anchor="center", rotate=True, rotation="90", resize=True, target="360p", changeSpeed=True, speed=1.5, keepPitch=True))
    def _(p, r):
        video(p, 360, 360, 2, by=0.25)
        same(corners(p), ["blue", "red", "yellow", "lime"])

    case("to-webm", "video-editor", "b.mp4", e(format="webm", trim=True, trimStart=0, trimEnd=2, precision="precise"))(lambda p, r: video(p, 640, 360, 2, v=probe(p)["v"] if probe(p)["v"] in ("vp8", "vp9") else "vp9", a="opus", by=0.2))
    case("to-webm-tall", "video-editor", "turned.mp4", e(format="webm", mute=True, silentTrack=False, crop=True, aspect="9:16", anchor="center"))(lambda p, r: (same((probe(p)["w"], probe(p)["h"]), (720, 1280)), same(corners(p), ["lime", "yellow", "red", "blue"])))
    case("webm-in", "video-editor", "v.webm", e(trim=True, trimStart=0.5, trimEnd=2, precision="precise", format="mp4"))(lambda p, r: video(p, 640, 360, 1.5, by=0.2))
    case("avi-in", "video-editor", "old.avi", e(rotate=True, rotation="90"))(lambda p, r: video(p, 480, 640, 3, by=0.2))
    case("hdr", "video-editor", "hdr.mp4", e(resize=True, target="240p" if False else "360p", mute=True, silentTrack=False))(lambda p, r: video(p, 640, 360, 2, a=None))
    case("nothing-left", "video-editor", "a.mp4", e(cut=True, cutStart=0, cutEnd=8), error="INVALID_OPTIONS")
    case("broken", "video-editor", "broken.mp4", e(rotate=True, rotation="90"), error="CORRUPT_FILE")
    case("fake", "video-editor", "fake.mp4", e(rotate=True, rotation="90"), error="UNSUPPORTED_FORMAT")

    for level, most in (("light", .8), ("medium", .55), ("strong", .4)):
        case(f"compress-{level}", "video-compressor", "a.mp4", {"level": level, "resolution": "original", "format": "mp4"})(lambda p, r, most=most: (video(p, 1280, 720, 8), near(p.stat().st_size / (IN / "a.mp4").stat().st_size, most / 2, most / 2)))
    case("compress-small", "video-compressor", "a.mp4", {"level": "medium", "resolution": "480", "format": "mp4"})(lambda p, r: video(p, 854, 480, 8))

    case("mkv-to-mp4", "video-converter", "k.mkv", {**CONVERT, "format": "mp4"})(lambda p, r: video(p, 640, 360, 3))
    case("to-mov", "video-converter", "a.mp4", {**CONVERT, "format": "mov"})(lambda p, r: (video(p, 1280, 720, 8), same(p.read_bytes()[8:12], b"qt  ")))
    case("to-small-fps", "video-converter", "a.mp4", {**CONVERT, "format": "mp4", "resolution": "360", "fps": "15"})(lambda p, r: near(video(p, 640, 360, 8)["fps"], 15, 1))
    case("3gp-in", "video-converter", "p.3gp", {**CONVERT, "format": "mp4"})(lambda p, r: video(p, 352, 288, 3, by=0.25))
    case("to-gif", "video-converter", "b.mp4", {**CONVERT, "format": "gif"})(lambda p, r: near(probe(p)["d"], 3, 0.15))

    for f, codec in (("mp3", "mp3"), ("wav", "pcm_s16le"), ("m4a", "aac"), ("aac", "aac"), ("flac", "flac"), ("ogg", "opus")):
        def check(p, r, f=f, codec=codec):
            q = probe(p)
            same((q["a"], q["v"], q["ch"]), (codec, None, 2))
            near(q["d"], 8, 0.25)
            near(pitch(p), 440, 3)
            near(len(sound(p)) / 48000, 8, 0.1)
        case(f"audio-{f}", "video-to-audio", "a.mp4", {**AUDIO, "format": f})(check)

    @case("audio-mono-22k", "audio-converter", "song.wav", {**AUDIO, "format": "mp3", "bitrate": "64", "sampleRate": "22050", "channels": "mono"})
    def _(p, r):
        q = probe(p)
        same((q["rate"], q["ch"]), (22050, 1))
        near(q["kbps"], 64, 4)
        near(pitch(p), 440, 3)

    for f in ("song.mp3", "song.flac", "song.ogg", "song.opus"):
        case(f"from-{f.split('.')[1]}", "audio-converter", f, {**AUDIO, "format": "wav"})(lambda p, r: (near(probe(p)["d"], 5, 0.12), near(pitch(p), 440, 3), near(20 * math.log10(np.sqrt(np.mean(sound(p) ** 2)) / np.sqrt(np.mean(sound(IN / "song.wav") ** 2))), 0, 0.7)))
    case("audio-quality", "audio-converter", "song.wav", {**AUDIO, "format": "wav", "sampleRate": "48000"})(lambda p, r: purity(p))

    case("extract-aac", "audio-extractor", "a.mp4")(lambda p, r: (same(probe(p)["a"], "aac"), near(probe(p)["d"], 8, 0.1), near(pitch(p), 440, 3)))
    case("extract-mp3", "audio-extractor", "k.mkv")(lambda p, r: (same(probe(p)["fmt"], "mp3"), near(probe(p)["d"], 3, 0.1)))
    case("extract-opus", "audio-extractor", "v.webm")(lambda p, r: (same(probe(p)["a"], "opus"), near(probe(p)["d"], 3, 0.1)))
    case("extract-none", "audio-extractor", "silent.mp4", error="NO_AUDIO_TRACK")

    @case("denoise", "noise-reduction", "noisy.wav", {"strength": "medium", "highpass": True})
    def _(p, r):
        clean, before, after = sound(IN / "voice.wav"), sound(IN / "noisy.wav"), sound(p)
        near(len(after), len(clean), 10)
        gaps = (np.sin(2 * np.pi * 0.8 * np.arange(len(clean)) / 48000) < -0.3) & (np.arange(len(clean)) > 48000 * 2)
        voice = (np.sin(2 * np.pi * 0.8 * np.arange(len(clean)) / 48000) > 0.3) & (np.arange(len(clean)) > 48000 * 2)
        db = lambda x: 20 * np.log10(np.sqrt(np.mean(x ** 2)))
        quieter = db(before[gaps]) - db(after[gaps])
        kept = db(after[voice]) - db(before[voice])
        r["note"] = f"hiss down {quieter:.1f} dB, voice {kept:+.1f} dB"
        assert quieter > 9, r["note"]
        assert abs(kept) < 1.5, r["note"]

    @case("denoise-video", "noise-reduction", "a.mp4", {"strength": "light", "highpass": False})
    def _(p, r):
        video(p, 1280, 720, 8)
        # The picture must be the very same data.
        h = lambda f: sh("ffmpeg", "-v", "error", "-i", f, "-map", "0:v", "-c", "copy", "-f", "md5", "-")
        same(h(p), h(IN / "a.mp4"))

    @case("louder", "volume-booster", "quiet.wav", {"mode": "gain", "gain": 6, "limiter": True})
    def _(p, r):
        near(20 * math.log10(np.sqrt(np.mean(sound(p) ** 2)) / np.sqrt(np.mean(sound(IN / "quiet.wav") ** 2))), 6, 0.2)

    @case("limited", "volume-booster", "voice.wav", {"mode": "gain", "gain": 20, "limiter": True})
    def _(p, r):
        top = np.abs(sound(p)).max()
        assert 0.9 < top <= 0.975, f"peak {top}"

    case("normalized", "volume-booster", "quiet.wav", {"mode": "normalize"})(lambda p, r: near(lufs(p), -16, 0.7))
    case("normalized-webm", "volume-booster", "v.webm", {"mode": "normalize"})(lambda p, r: (video(p, 640, 360, 3, v="vp9", a="opus"), near(lufs(p), -16, 1)))

    case("thumb", "thumbnail-extractor", "turned.mp4", {"mode": "single", "time": 1, "format": "jpg"})(lambda p, r: (same(Image.open(p).size, (720, 1280)), same(corners(p), ["lime", "yellow", "red", "blue"])))
    case("thumb-grid", "thumbnail-extractor", "a.mp4", {"mode": "grid", "grid": "9", "format": "png"})(lambda p, r: same(Image.open(p).size, (1456, 826)))

    @case("gif", "gif-maker", "quad.mp4", {"start": 1, "duration": 1.5, "fps": "15", "width": "320", "loop": True})
    def _(p, r):
        im = Image.open(p)
        same(im.size, (320, 180))
        same(im.info.get("loop"), 0)
        ms = 0
        for i in range(im.n_frames):
            im.seek(i)
            ms += im.info["duration"]
        near(ms, 1500, 40)  # whole frames only
        same(corners(p), ["red", "lime", "blue", "yellow"])

    @case("gif-moving", "gif-maker", "a.mp4", {"start": 0, "duration": 2, "fps": "10", "width": "480", "loop": False})
    def _(p, r):
        im = Image.open(p)
        same(im.n_frames, 20)
        assert "loop" not in im.info
        raw = np.frombuffer(sh("ffmpeg", "-v", "error", "-ss", 1.5, "-i", IN / "a.mp4", "-frames:v", "1", "-vf", "scale=480:270", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"), np.uint8).reshape(270, 480, 3).astype(float)
        im.seek(15)
        got = np.array(im.convert("RGB")).astype(float)
        psnr = 10 * math.log10(255 ** 2 / np.mean((raw - got) ** 2))
        r["note"] = f"{p.stat().st_size // 1024} KB, {psnr:.1f} dB"
        assert psnr > 24, r["note"]

    def moving(p, r, seconds, sounds):
        w = webp(p)
        same((w["w"], w["h"], r["moving"], r["sound"]), (512, 512, True, sounds))
        assert w["size"] <= 500_000 and w["n"] > 1, f"{w['size']} bytes, {w['n']} pictures"
        near(w["ms"], seconds * 1000, 80)
        r["note"] = f"{w['size'] // 1000} KB, {w['n']} pictures"
        if sounds:
            o = p.with_suffix(".opus")
            q = probe(o)
            same((q["a"], q["ch"]), ("opus", 1))
            assert o.stat().st_size <= 256_000 and q["d"] <= 10, "sound too long or large"
            near(q["d"], min(seconds, 9.9), 0.1)
            near(pitch(o), 440, 4)
            pages(o)
            r["note"] += f", sound {o.stat().st_size // 1000} KB"
        tray = Image.open(p.with_suffix(".png"))
        same(tray.size, (96, 96))
        assert p.with_suffix(".png").stat().st_size < 50_000
        return w

    case("sticker", "sticker-maker", "a.mp4", STICKER)(lambda p, r: moving(p, r, 3, True))

    @case("sticker-whole", "sticker-maker", "quad.mp4", {**STICKER, "duration": 2})
    def _(p, r):
        f = moving(p, r, 2, False)["frames"][0]
        same([int(f[40, 256, 3]), int(f[256, 256, 3])], [0, 255])
        same([colour(f[180, 60, :3]), colour(f[340, 450, :3])], ["red", "yellow"])

    @case("sticker-circle", "sticker-maker", "turned.mp4", {**STICKER, "framing": "fill", "shape": "circle", "duration": 2})
    def _(p, r):
        w = moving(p, r, 2, False)
        for f in (w["frames"][0], w["frames"][-1]):
            same([int(f[10, 10, 3]), int(f[256, 256, 3]), int(f[256, 4, 3])], [0, 255, 255])
            same([colour(f[150, 150, :3]), colour(f[150, 360, :3])], ["lime", "yellow"])

    @case("sticker-long", "sticker-maker", "a.mp4", {**STICKER, "duration": 10})
    def _(p, r):
        w = moving(p, r, 8, True)
        # Later pictures are only the changes; put together they must still look right.
        raw = np.frombuffer(sh("ffmpeg", "-v", "error", "-ss", 7.4, "-i", IN / "a.mp4", "-frames:v", "1", "-vf", "scale=512:288", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"), np.uint8).reshape(288, 512, 3).astype(float)
        i = min(len(w["frames"]) - 1, int(7.4 / 8 * len(w["frames"])))
        psnr = max(10 * math.log10(255 ** 2 / np.mean((raw - w["frames"][k][112:400, :, :3].astype(float)) ** 2)) for k in range(max(0, i - 2), min(len(w["frames"]), i + 3)))
        r["note"] += f", {psnr:.1f} dB"
        assert psnr > 17, r["note"]

    case("sticker-noise", "sticker-maker", "noise.mp4", {**STICKER, "duration": 6})(lambda p, r: moving(p, r, 6, False))
    case("sticker-gif", "sticker-maker", "anim.gif", {**STICKER, "duration": 2})(lambda p, r: moving(p, r, 2, False))

    def still(p, r):
        w = webp(p)
        same((w["w"], w["h"], w["n"], r["moving"]), (512, 512, 1, False))
        assert w["size"] <= 100_000, w["size"]
        r["note"] = f"{w['size'] // 1000} KB"
        return w["frames"][0]

    @case("sticker-photo", "sticker-maker", "photo.jpg", {**STICKER, "framing": "fill", "shape": "rounded"})
    def _(p, r):
        f = still(p, r)
        same([colour(f[60, 256, :3]), colour(f[450, 256, :3]), int(f[2, 2, 3])], ["red", "blue", 0])

    @case("sticker-clear", "sticker-maker", "clear.png", STICKER)
    def _(p, r):
        f = still(p, r)
        same([int(f[256, 40, 3]), int(f[256, 256, 3])], [0, 255])

    case("sticker-busy", "sticker-maker", "busy.png", {**STICKER, "framing": "fill", "shape": "square"})(lambda p, r: still(p, r))


def purity(path):
    """How far everything that isn't the tone lies below it."""
    x = sound(path)[24000:-24000]
    s = np.abs(np.fft.rfft(x * np.blackman(len(x)))) ** 2
    k = int(np.argmax(s))
    tone = s[max(0, k - 12):k + 13].sum()
    db = 10 * math.log10(tone / (s.sum() - tone))
    assert db > 70, f"only {db:.0f} dB clean"


def pages(path):
    """WhatsApp refuses sounds with holes in their timestamps."""
    b, at, last = path.read_bytes(), 0, -1
    while at < len(b):
        assert b[at:at + 4] == b"OggS", "bad Ogg page"
        g = struct.unpack("<q", b[at + 6:at + 14])[0]
        n = b[at + 26]
        if g > 0:
            assert g > last, "time goes backwards"
            last = g
        at += 27 + n + sum(b[at + 27:at + 27 + n])
    err = subprocess.run(["ffmpeg", "-v", "warning", "-i", str(path), "-fps_mode", "passthrough", "-enc_time_base", "demux", "-f", "null", "-"], capture_output=True).stderr.decode(errors="replace")
    assert not err.strip(), err[:200]


# ── Run ──────────────────────────────────────────────────────────────────

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="")
    ap.add_argument("--judge", action="store_true", help="look at the last results again without running")
    args = ap.parse_args()
    fixtures()
    cases()
    only = set(filter(None, args.only.split(",")))
    todo = [c for c in CASES if not only or c["name"] in only]
    if not args.judge:
        shutil.rmtree(OUT, ignore_errors=True)
        apk = ROOT / "build/app/outputs"
        for f in (apk / "flutter-apk/app-debug.apk", next(apk.rglob("*androidTest.apk"))):
            adb("install", "-r", "-t", f)
        adb("shell", "rm", "-rf", "/data/local/tmp/check")
        adb("push", IN, "/data/local/tmp/check/in")
        adb("shell", "chmod", "-R", "a+rX", "/data/local/tmp/check")
        adb("shell", f"run-as {APP} sh -c 'mkdir -p files && rm -rf files/check && cp -r /data/local/tmp/check files/check'")
        OUT.mkdir(parents=True)
        report = []
        # Small lots: one stuck case then costs its own lot only, and says which it was.
        for at in range(0, len(todo), LOT):
            lot = todo[at : at + LOT]
            (WORK / "cases.json").write_text(json.dumps([{k: c[k] for k in ("name", "tool", "inputs", "options")} for c in lot]))
            adb("push", WORK / "cases.json", "/data/local/tmp/check/cases.json")
            adb("shell", "chmod", "a+r", "/data/local/tmp/check/cases.json")
            adb("shell", f"run-as {APP} sh -c 'rm -f files/check/report.json; cp /data/local/tmp/check/cases.json files/check/cases.json'")
            began = time.time()
            try:
                said = adb("shell", "am", "instrument", "-w", "-e", "class", f"{APP}.CasesTest", f"{APP}.test/androidx.test.runner.AndroidJUnitRunner", check=False, timeout=240).decode(errors="replace")
                if "OK (" not in said:
                    print(said[-1500:])
            except subprocess.TimeoutExpired:
                print("  no answer in 240 s")
                adb("shell", "am", "force-stop", APP, check=False, timeout=20)
            packed = adb("exec-out", f"run-as {APP} sh -c 'cd files/check && tar cf - out report.json'", check=False, timeout=60)
            (WORK / "out.tar").write_bytes(packed)
            shutil.unpack_archive(WORK / "out.tar", WORK, filter="data")
            report += json.loads((WORK / "report.json").read_text())
            print(f"  {at + len(lot)} of {len(todo)} run, {time.time() - began:.0f} s", flush=True)
        (WORK / "report.json").write_text(json.dumps(report))
        adb("shell", f"run-as {APP} rm -rf files/check")
        adb("shell", "rm", "-rf", "/data/local/tmp/check")
    report = {r["name"]: r for r in json.loads((WORK / "report.json").read_text())}
    bad = 0
    for c in todo:
        r = report.get(c["name"], {"error": "MISSING"})
        try:
            if c["name"] == "hdr" and r.get("detail", "").startswith("no HDR conversion"):
                r["note"] = "this device can't convert HDR and says so: check on a phone that can"
            elif c["error"]:
                same(r.get("error"), c["error"])
            else:
                assert "error" not in r, f"{r['error']}: {r.get('detail', '')[:700]}"
                c["check"](OUT / r["file"], r)
            state = "ok  "
        except Exception as x:
            bad += 1
            state = "FAIL"
            r["note"] = f"{type(x).__name__} {x}".replace("\n", "\n        ")
        print(f"{state} {c['name']:<18} {r.get('ms', 0) / 1000:5.1f}s  {r.get('note', '')}")
    print(f"\n{len(todo) - bad} of {len(todo)} passed")
    sys.exit(bad > 0)


main()
