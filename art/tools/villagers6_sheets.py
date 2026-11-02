#!/usr/bin/env python3
"""Labels and assembles the villagers v3 harness captures (game/scenes/dev/villagers_v3_test.tscn, written to
--out, by default build/xdg-villagers6/raw, or $VILLAGERS6_RAW) into report images in
build/villagers/:

  clip_<clip>.jpg   both contact sheets of a clip, stacked, with a header
  fade.jpg          the fade-away sequence, 2 x 5 frames with their times
  arrive.jpg        the arrival shimmer, 4 frames
  weary.jpg         weariness 0, 1/3, 2/3, 1

.venv/bin/python art/tools/villagers6_sheets.py
"""
import os
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[2]
DIR = ROOT / "build/villagers"
RAW = Path(os.environ.get("VILLAGERS6_RAW", "build/xdg-villagers6/raw"))
CLIPS = ["build", "carry_pole", "cheer", "run", "look_up", "weary", "lie"]
GROUPS = ["woman, man, elder woman, elder man, keeper", "gatherer, mother, girl, boy, toddler"]
FADE_TIMES = [0.6, 2.2, 3.3, 3.9, 4.6, 5.2, 5.8, 6.5, 7.2, 8.0]


def font(size):
    for f in ("/usr/share/fonts/TTF/DejaVuSans.ttf", "/usr/share/fonts/dejavu/DejaVuSans.ttf",
              "/usr/share/fonts/noto/NotoSans-Regular.ttf"):
        if Path(f).exists():
            return ImageFont.truetype(f, size)
    return ImageFont.load_default()


def header(img, text, h=34):
    out = Image.new("RGB", (img.width, img.height + h), (24, 26, 30))
    out.paste(img, (0, h))
    ImageDraw.Draw(out).text((10, 7), text, fill=(235, 230, 215), font=font(18))
    return out


def label(img, text):
    d = ImageDraw.Draw(img)
    f = font(22)
    d.rectangle([0, 0, d.textlength(text, font=f) + 16, 32], fill=(24, 26, 30))
    d.text((8, 4), text, fill=(235, 230, 215), font=f)
    return img


def main():
    for clip in CLIPS:
        parts = []
        for g, names in zip("ab", GROUPS):
            p = RAW / f"sheet_{clip}_{g}.png"
            if p.exists():
                parts.append(header(Image.open(p).convert("RGB"), f"{clip}: {names} (front to back), phases left to right"))
        if parts:
            out = Image.new("RGB", (parts[0].width, sum(p.height for p in parts)))
            y = 0
            for p in parts:
                out.paste(p, (0, y))
                y += p.height
            out.save(DIR / f"clip_{clip}.jpg", quality=86)
            print("clip", clip)
    frames = [RAW / f"fade_{i:02d}.png" for i in range(len(FADE_TIMES))]
    if all(f.exists() for f in frames):
        ims = [label(Image.open(f).convert("RGB").resize((640, 360), Image.LANCZOS), f"{t:.1f} s")
               for f, t in zip(frames, FADE_TIMES)]
        out = Image.new("RGB", (640 * 2, 360 * 5))
        for i, im in enumerate(ims):
            out.paste(im, ((i % 2) * 640, (i // 2) * 360))
        header(out, "fade_away: lie down, a warm glow, then petals and light (woman, elder man, girl)").save(DIR / "fade.jpg", quality=86)
        print("fade")
    frames = [RAW / f"arrive_{i:02d}.png" for i in range(4)]
    if all(f.exists() for f in frames):
        ims = [label(Image.open(f).convert("RGB").resize((640, 360), Image.LANCZOS), t)
               for f, t in zip(frames, ["0.3 s", "0.6 s", "1.0 s", "1.6 s"])]
        out = Image.new("RGB", (1280, 720))
        for i, im in enumerate(ims):
            out.paste(im, ((i % 2) * 640, (i // 2) * 360))
        header(out, "appear + appear_glow: an arrival (gatherer, toddler, mother)").save(DIR / "arrive.jpg", quality=86)
        print("arrive")
    p = RAW / "weary.png"
    if p.exists():
        header(Image.open(p).convert("RGB"), "set_weary 0, 1/3, 2/3, 1 (front: man sitting weary from 1/3 on; back: woman idle)").save(
            DIR / "weary.jpg", quality=86)
        print("weary")


if __name__ == "__main__":
    main()
