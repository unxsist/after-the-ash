#!/usr/bin/env python3
"""Install the GPT-image spell bar kits (art/inbox/spell_*) into the game.

    .venv/bin/python art/tools/spell_ui_assets.py

Trims, centres and scales each piece and writes it to game/assets/ui/spells/. Pieces that are stacked
in the game are normalised so they line up without per-piece offsets in code:
- spell icons: the painted disc fills the canvas, with a clean anti-aliased circular edge;
- slot_ring: the ring is centred and its centre line sits at RING_AT of the half-width
  (spell_bar.gd draws the icon at that diameter, so its edge hides under the gold);
- slot_halo: its brightest circle sits at the same radius as the ring at HALO_SCALE times the size;
- orb layers: the sphere fills the glass/liquid/shine canvas; the frame canvas is ORB_FRAME times wider;
- target rings (painted white on black): an albedo texture (white, alpha = light) and a glow texture
  (emission, black = nothing), with the ring centre line at TARGET_RING_AT of the half-width.
"""
import json
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
INBOX = ROOT / "art/inbox"
OUT = ROOT / "game/assets/ui/spells"

RING_AT = 0.86        # slot ring centre line / half-width
HALO_SCALE = 1.6      # halo canvas size / ring canvas size
ORB_FRAME = 1.6       # orb frame canvas size / sphere diameter
TARGET_RING_AT = 0.86

ICONS = ["rain", "spring", "seed", "uplift", "volcano"]
GEMS = ["tide", "stone", "ember", "bloom"]


def rgba(path: Path) -> Image.Image:
    return Image.open(path).convert("RGBA")


def fit(im: Image.Image, size) -> Image.Image:
    if isinstance(size, tuple):
        return im.resize(size, Image.LANCZOS)
    s = size / max(im.size)
    return im.resize((max(1, round(im.width * s)), max(1, round(im.height * s))), Image.LANCZOS)


def trim(im: Image.Image, pad: int = 4, threshold: int = 8) -> Image.Image:
    box = im.getchannel("A").point(lambda a: 255 if a > threshold else 0).getbbox()
    if not box:
        return im
    l, t, r, b = box
    return im.crop((max(l - pad, 0), max(t - pad, 0), min(r + pad, im.width), min(b + pad, im.height)))


def square_around(im: Image.Image, cx: float, cy: float, half: float, fill=(0, 0, 0, 0)) -> Image.Image:
    """A square crop of half-width `half` centred on (cx, cy), padded where it leaves the image."""
    side = int(round(half * 2))
    out = Image.new(im.mode, (side, side), fill if im.mode == "RGBA" else fill[:3])
    out.paste(im, (int(round(half - cx)), int(round(half - cy))))
    return out


def circle_mask(size: int, radius_frac: float = 0.5, soft_px: float = 1.5) -> Image.Image:
    yy, xx = np.mgrid[0:size, 0:size] + 0.5
    d = np.hypot(xx - size / 2, yy - size / 2)
    r = size * radius_frac
    a = np.clip((r - d) / soft_px + 0.5, 0.0, 1.0)
    return Image.fromarray((a * 255).astype(np.uint8), "L")


def ring_radius(alpha: np.ndarray, cx: float, cy: float, threshold: int = 128) -> float:
    """Mean radius of the ring's centre line, from rays cast in 64 directions (skipping ornaments)."""
    radii = []
    for ang in np.linspace(0, 2 * np.pi, 64, endpoint=False):
        dx, dy = np.cos(ang), np.sin(ang)
        hits = []
        for r in np.arange(0, min(alpha.shape) / 2, 0.5):
            x, y = int(cx + dx * r), int(cy + dy * r)
            if 0 <= x < alpha.shape[1] and 0 <= y < alpha.shape[0] and alpha[y, x] > threshold:
                hits.append(r)
            elif hits:
                break
        if hits:
            radii.append((hits[0] + hits[-1]) / 2)
    radii = np.array(radii)
    med = np.median(radii)
    return float(np.mean(radii[np.abs(radii - med) < med * 0.04]))


def disc_center(alpha: np.ndarray, threshold: int = 128):
    ys, xs = np.nonzero(alpha > threshold)
    return (xs.min() + xs.max() + 1) / 2, (ys.min() + ys.max() + 1) / 2, (xs.max() - xs.min() + 1) / 2


def save(im: Image.Image, name: str) -> None:
    im.save(OUT / name, optimize=True)
    print(f"game/assets/ui/spells/{name}: {im.size}")


def icons() -> None:
    for name in ICONS:
        im = rgba(INBOX / f"spell_icons/icon_{name}.png")
        cx, cy, r = disc_center(np.asarray(im.getchannel("A")))
        # Crop just inside the painted edge so no soft fringe survives, then cut a clean circle.
        disc = square_around(im, cx, cy, r - 3)
        disc = fit(disc, (384, 384))
        disc.putalpha(circle_mask(384))
        save(disc, f"{name}.png")


def slot_ring() -> dict:
    im = rgba(INBOX / "spell_kit/slot_ring.png")
    a = np.asarray(im.getchannel("A"))
    # The ring is a circle: its centre is the middle of its left/right and bottom extents.
    ys, xs = np.nonzero(a > 128)
    cx = (xs.min() + xs.max() + 1) / 2
    cy = (ys.max() + 1) - (xs.max() - xs.min() + 1) / 2
    r = ring_radius(a, cx, cy)
    out = square_around(im, cx, cy, r / RING_AT)
    save(fit(out, (320, 320)), "slot_ring.png")
    return {"ring_center": [cx, cy], "ring_radius": r}


def slot_halo() -> None:
    im = Image.open(INBOX / "spell_kit/slot_halo.png").convert("RGB")
    lum = np.asarray(im.convert("L")).astype(float)
    h, w = lum.shape
    cy, cx = h / 2, w / 2
    yy, xx = np.mgrid[0:h, 0:w]
    d = np.hypot(xx + 0.5 - cx, yy + 0.5 - cy).astype(int)
    prof = np.bincount(d.ravel(), lum.ravel()) / np.maximum(np.bincount(d.ravel()), 1)
    peak = float(np.argmax(prof[: min(h, w) // 2]))
    # The ring's centre line (RING_AT of the ring canvas half) times HALO_SCALE: the halo canvas half.
    half = peak / (RING_AT / HALO_SCALE)
    out = square_around(im.convert("RGBA"), cx, cy, half, (0, 0, 0, 255)).convert("RGB")
    save(fit(out, (384, 384)), "slot_halo.png")


def gems() -> None:
    for g in GEMS:
        save(fit(trim(rgba(INBOX / f"spell_kit/gem_{g}.png")), 72), f"gem_{g}.png")


def kit() -> None:
    save(fit(trim(rgba(INBOX / "spell_kit/key_frame.png")), 64), "key_frame.png")
    save(fit(trim(rgba(INBOX / "spell_kit/tooltip.png"), pad=0), (512, 256)), "tooltip.png")
    save(fit(trim(rgba(INBOX / "spell_kit/tooltip_pointer.png")), 72), "tooltip_pointer.png")
    vine = trim(rgba(INBOX / "spell_kit/bar_vine.png"))
    save(fit(vine, 1400), "bar_vine.png")


def orb() -> None:
    for layer in ["glass", "liquid", "shine"]:
        im = rgba(INBOX / f"spell_orb/orb_{layer}.png")
        cx, cy, r = disc_center(np.asarray(im.getchannel("A")), 100)
        out = fit(square_around(im, cx, cy, r), (320, 320))
        if layer != "shine":
            mask = np.minimum(np.asarray(out.getchannel("A")), np.asarray(circle_mask(320)))
            out.putalpha(Image.fromarray(mask))
        save(out, f"orb_{layer}.png")
    # The frame's hole is the sphere: centre on the glass sphere and keep the same scale.
    glass = rgba(INBOX / "spell_orb/orb_glass.png")
    cx, cy, r = disc_center(np.asarray(glass.getchannel("A")), 100)
    frame = rgba(INBOX / "spell_orb/orb_frame.png")
    save(fit(square_around(frame, cx, cy, r * ORB_FRAME), (512, 512)), "orb_frame.png")


def target() -> None:
    for name in ["target_ring", "target_wash"]:
        lum = Image.open(INBOX / f"spell_target/{name}.png").convert("L")
        w, h = lum.size
        if name == "target_ring":
            a = np.asarray(lum)
            r = ring_radius(a, w / 2, h / 2, 90)
            half = r / TARGET_RING_AT
        else:
            half = w / 2
        lum = square_around(lum.convert("RGBA"), w / 2, h / 2, half, (0, 0, 0, 255)).convert("L")
        lum = fit(lum, (512, 512))
        # Albedo: white, the light as alpha. Glow (emission): the light itself on black.
        white = Image.new("RGBA", lum.size, (255, 255, 255, 255))
        white.putalpha(lum)
        save(white, f"{name}.png")
        save(lum.convert("RGB"), f"{name}_glow.png")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    report = {}
    steps = [("icons", icons), ("slot_ring", slot_ring), ("slot_halo", slot_halo), ("gems", gems),
             ("kit", kit), ("orb", orb), ("target", target)]
    for name, step in steps:
        try:
            r = step()
            if r:
                report[name] = r
        except FileNotFoundError as e:
            print(f"skipped {name}: {e.filename} missing")
    if report:
        print(json.dumps(report, indent=1))


if __name__ == "__main__":
    main()
