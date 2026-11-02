#!/usr/bin/env python3
"""Install the GPT-image HUD kits (art/inbox/hud_*) into the game.

    .venv/bin/python art/tools/hud_assets.py

Writes game/assets/ui/hud/ (HUD pieces) and game/assets/ui/portraits/ (dialogue portraits). Pieces are
trimmed, centred and scaled to their in-game size; sheets are cut into their cells; art painted as light
on black is either kept as RGB (additive blending in the game) or turned into white-with-alpha (masks,
decals). Ring-shaped pieces are re-centred on the ring so they stack without per-piece offsets.
"""
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
INBOX = ROOT / "art/inbox"
HUD = ROOT / "game/assets/ui/hud"
PORTRAITS = ROOT / "game/assets/ui/portraits"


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


def trim_dark(im: Image.Image, pad: int = 8, threshold: int = 10) -> Image.Image:
    """Crops light-on-black art to its lit area."""
    lum = im.convert("L").point(lambda v: 255 if v > threshold else 0)
    box = lum.getbbox()
    if not box:
        return im
    l, t, r, b = box
    return im.crop((max(l - pad, 0), max(t - pad, 0), min(r + pad, im.width), min(b + pad, im.height)))


def square(im: Image.Image, fill=(0, 0, 0, 0)) -> Image.Image:
    """Pads to a square around the centre."""
    side = max(im.size)
    out = Image.new(im.mode, (side, side), fill if im.mode == "RGBA" else fill[:3])
    out.paste(im, ((side - im.width) // 2, (side - im.height) // 2))
    return out


def black_floor(im: Image.Image, floor: int = 6) -> Image.Image:
    """Light-on-black art: crushes the near-black noise so additive blending adds nothing there."""
    a = np.asarray(im.convert("RGB")).astype(np.float32)
    a = np.clip((a - floor) * 255.0 / (255.0 - floor), 0, 255)
    return Image.fromarray(a.astype(np.uint8), "RGB")


def light_to_alpha(im: Image.Image, gain: float = 1.0) -> Image.Image:
    """Light-on-black art as white with alpha = brightness (decals, dark masks)."""
    a = np.asarray(im.convert("L")).astype(np.float32) / 255.0
    a = np.clip((a - 0.02) / 0.98 * gain, 0.0, 1.0)
    out = np.zeros(a.shape + (4,), np.uint8)
    out[..., :3] = 255
    out[..., 3] = (a * 255).astype(np.uint8)
    return Image.fromarray(out, "RGBA")


def cells(im: Image.Image, cols: int, rows: int) -> list[Image.Image]:
    w, h = im.width // cols, im.height // rows
    return [im.crop((c * w, r * h, (c + 1) * w, (r + 1) * h)) for r in range(rows) for c in range(cols)]


def ring_center(alpha: np.ndarray, threshold: int = 128) -> tuple[float, float, float]:
    """Centre and radius of the dominant ring: from rays cast in 64 directions (outermost solid run
    of the first hit), robust against ornaments on one side."""
    h, w = alpha.shape
    cy, cx = h / 2, w / 2
    for _ in range(3):
        pts = []
        for ang in np.linspace(0, 2 * np.pi, 64, endpoint=False):
            dx, dy = np.cos(ang), np.sin(ang)
            for r in np.arange(min(h, w) * 0.2, min(h, w) / 2, 0.5):
                x, y = int(cx + dx * r), int(cy + dy * r)
                if 0 <= x < w and 0 <= y < h and alpha[y, x] > threshold:
                    pts.append((cx + dx * r, cy + dy * r))
                    break
        p = np.array(pts)
        # Least-squares circle through the inner edge hits.
        A = np.c_[2 * p[:, 0], 2 * p[:, 1], np.ones(len(p))]
        b = (p ** 2).sum(1)
        sol, *_ = np.linalg.lstsq(A, b, rcond=None)
        res = np.abs(np.hypot(p[:, 0] - sol[0], p[:, 1] - sol[1]) - np.sqrt(sol[2] + sol[0] ** 2 + sol[1] ** 2))
        keep = res < np.percentile(res, 70) + 2.0
        A, b = A[keep], b[keep]
        sol, *_ = np.linalg.lstsq(A, b, rcond=None)
        cx, cy = sol[0], sol[1]
    r = np.sqrt(sol[2] + cx ** 2 + cy ** 2)
    return cx, cy, r


def centred_on(im: Image.Image, cx: float, cy: float, half: float) -> Image.Image:
    side = int(round(half * 2))
    fill = (0, 0, 0, 0) if im.mode == "RGBA" else (0, 0, 0)
    out = Image.new(im.mode, (side, side), fill)
    out.paste(im, (int(round(half - cx)), int(round(half - cy))))
    return out


def save(im: Image.Image, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    im.save(path, optimize=True)
    print(f"  {path.relative_to(ROOT)}  {im.size[0]}x{im.size[1]} {im.mode}")


# --- Pieces ------------------------------------------------------------------------------------------

def portraits() -> None:
    src = INBOX / "hud_portraits"
    for name in ["keeper", "elder", "child", "gatherer"]:
        if (src / f"{name}.png").exists():
            save(fit(Image.open(src / f"{name}.png").convert("RGB"), (512, 512)), PORTRAITS / f"{name}.png")
    # Liora (the heroine) came later, with the same framing as the villagers.
    if (INBOX / "hud_liora" / "liora.png").exists():
        save(fit(Image.open(INBOX / "hud_liora" / "liora.png").convert("RGB"), (512, 512)), PORTRAITS / "liora.png")
    # The echo's second take (an edit pass toward the mockup's smoother face) replaces the first.
    echo = INBOX / "hud_echo2" / "echo.png"
    if not echo.exists():
        echo = src / "echo.png"
    if echo.exists():
        save(black_floor(fit(Image.open(echo).convert("RGB"), (512, 512))), PORTRAITS / "echo.png")


def talk() -> None:
    src = INBOX / "hud_kit_talk"
    if (src / "talk_plate.png").exists():
        # Sliced in the game with margins (40, 50, 70, 50): the ornaments sit in the right-hand corners.
        save(fit(trim(rgba(src / "talk_plate.png"), pad=2, threshold=40), 1024), HUD / "talk_plate.png")
    if (src / "portrait_frame.png").exists():
        im = rgba(src / "portrait_frame.png")
        cx, cy, r = ring_center(np.asarray(im.getchannel("A")))
        # The ring's inner edge sits at 0.40 of the canvas width, so the portrait (drawn at 0.8 of the frame
        # size) hides its edge under the gold.
        half = r / 0.80
        save(fit(centred_on(im, cx, cy, half), (512, 512)), HUD / "portrait_frame.png")
    if (src / "name_rule.png").exists():
        save(fit(trim(rgba(src / "name_rule.png"), pad=3), 512), HUD / "name_rule.png")
    if (src / "echo_flourish.png").exists():
        save(black_floor(fit(trim_dark(Image.open(src / "echo_flourish.png").convert("RGB")), 768)), HUD / "echo_flourish.png")
    if (src / "echo_haze.png").exists():
        save(fit(light_to_alpha(Image.open(src / "echo_haze.png"), 1.15), (512, 192)), HUD / "echo_haze.png")
    if (src / "echo_motes.png").exists():
        save(black_floor(fit(Image.open(src / "echo_motes.png").convert("RGB"), (256, 256))), HUD / "echo_motes.png")


def hud() -> None:
    src = INBOX / "hud_kit_hud"
    if (src / "dial_frame.png").exists():
        im = rgba(src / "dial_frame.png")
        cx, cy, r = ring_center(np.asarray(im.getchannel("A")))
        # Inner edge of the ring at 0.36 of the canvas: the sky disc is drawn at 0.72 of the frame size.
        save(fit(centred_on(im, cx, cy, r / 0.72), (384, 384)), HUD / "dial_frame.png")
    if (src / "dial_sky.png").exists():
        im = rgba(src / "dial_sky.png")
        save(fit(square(trim(im, pad=0, threshold=128)), (384, 384)), HUD / "dial_sky.png")
    if (src / "sun_moon.png").exists():
        sun, moon = cells(rgba(src / "sun_moon.png"), 2, 1)
        save(fit(square(trim(sun)), 128), HUD / "dial_sun.png")
        save(fit(square(trim(moon)), 128), HUD / "dial_moon.png")
    if (src / "seasons.png").exists():
        for name, im in zip(["spring", "summer", "autumn", "winter"], cells(rgba(src / "seasons.png"), 2, 2)):
            save(fit(square(trim(im)), 96), HUD / f"season_{name}.png")
    if (src / "icons_a.png").exists():
        for name, im in zip(["people", "life", "check", "active"], cells(rgba(src / "icons_a.png"), 2, 2)):
            save(fit(square(trim(im)), 96), HUD / f"icon_{name}.png")
    if (src / "icons_b.png").exists():
        for name, im in zip(["pending", "info", "success", "warning"], cells(rgba(src / "icons_b.png"), 2, 2)):
            save(fit(square(trim(im)), 96), HUD / f"icon_{name}.png")
    # The second take (hud_kit_progress) has a proper glass rail; kept at full resolution (it is drawn
    # with uniform scaling so the bead caps keep their shape).
    for name in ["progress_track", "progress_fill"]:
        for kit in ["hud_kit_progress", "hud_kit_hud"]:
            if (INBOX / kit / f"{name}.png").exists():
                save(trim(rgba(INBOX / kit / f"{name}.png"), pad=3, threshold=30), HUD / f"{name}.png")
                break
    if (src / "objective_vine.png").exists():
        save(fit(trim(rgba(src / "objective_vine.png")), 512), HUD / "objective_vine.png")
    if (src / "toast_plate.png").exists():
        # Sliced in the game: the painted ends (a fifth of the width each) keep their shape.
        save(fit(trim(rgba(src / "toast_plate.png"), pad=2, threshold=40), 768), HUD / "toast_plate.png")


def world() -> None:
    src = INBOX / "hud_kit_world"
    if (src / "beacon_column.png").exists():
        save(black_floor(fit(Image.open(src / "beacon_column.png").convert("RGB"), (128, 512))), HUD / "beacon_column.png")
    if (src / "beacon_glyph.png").exists():
        save(black_floor(fit(square(trim_dark(Image.open(src / "beacon_glyph.png").convert("RGB")), (0, 0, 0)), (256, 256))), HUD / "beacon_glyph.png")
    if (src / "beacon_base.png").exists():
        save(fit(light_to_alpha(Image.open(src / "beacon_base.png")), (512, 512)), HUD / "beacon_base.png")
        save(black_floor(fit(Image.open(src / "beacon_base.png").convert("RGB"), (512, 512))), HUD / "beacon_base_glow.png")
    if (src / "edge_arrow.png").exists():
        save(fit(trim(rgba(src / "edge_arrow.png")), 256), HUD / "edge_arrow.png")
    if (src / "walk_ring.png").exists():
        save(fit(light_to_alpha(Image.open(src / "walk_ring.png")), (256, 256)), HUD / "walk_ring.png")
        save(black_floor(fit(Image.open(src / "walk_ring.png").convert("RGB"), (256, 256))), HUD / "walk_ring_glow.png")
    if (src / "cursors.png").exists():
        names = ["default", "hover", "cast", "walk", "invalid"]
        for name, im in zip(names, cells(rgba(src / "cursors.png"), 3, 2)):
            im = trim(im, pad=1)
            if name in ("cast", "invalid"):
                im = square(im)
            # Cursors show at 48 px (hardware cursors must stay small on every platform).
            save(fit(im, 48), HUD / f"cursor_{name}.png")


def main() -> None:
    portraits()
    talk()
    hud()
    world()


if __name__ == "__main__":
    main()
