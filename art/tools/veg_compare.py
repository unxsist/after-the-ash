# /// script
# dependencies = ["pillow"]
# ///
"""Report images for the vegetation part: before/after pairs and contact sheets (JPG).

uv run art/tools/veg_compare.py pair OUT.jpg BEFORE.png AFTER.png [label]
uv run art/tools/veg_compare.py sheet OUT.jpg COLS A.png[=label] B.png[=label] ...
uv run art/tools/veg_compare.py legend OUT.jpg MAP.png MAP_LOG title   (gallery --gallery=map output)
"""
import sys

from PIL import Image, ImageDraw, ImageFont


def font(size):
    for f in ("/usr/share/fonts/TTF/DejaVuSans-Bold.ttf", "/usr/share/fonts/dejavu/DejaVuSans-Bold.ttf",
              "/usr/share/fonts/noto/NotoSans-Bold.ttf"):
        try:
            return ImageFont.truetype(f, size)
        except OSError:
            pass
    return ImageFont.load_default()


def tag(img, text, size=22):
    if not text:
        return img
    d = ImageDraw.Draw(img)
    f = font(size)
    x0, y0, x1, y1 = d.textbbox((0, 0), text, font=f)
    d.rectangle((8, 8, 8 + x1 - x0 + 16, 8 + y1 - y0 + 14), fill=(0, 0, 0))
    d.text((16 - x0, 14 - y0), text, font=f, fill=(255, 255, 255))
    return img


def pair(out, before, after, label=""):
    a = Image.open(before).convert("RGB")
    b = Image.open(after).convert("RGB").resize(a.size)
    s = Image.new("RGB", (a.width * 2 + 8, a.height), (20, 20, 20))
    s.paste(tag(a, f"before {label}".strip()), (0, 0))
    s.paste(tag(b, f"after {label}".strip()), (a.width + 8, 0))
    s.save(out, quality=88)


def sheet(out, cols, items):
    ims = []
    for it in items:
        path, _, label = it.partition("=")
        ims.append(tag(Image.open(path).convert("RGB"), label))
    w, h = ims[0].size
    rows = (len(ims) + cols - 1) // cols
    s = Image.new("RGB", (cols * w + (cols - 1) * 6, rows * h + (rows - 1) * 6), (20, 20, 20))
    for i, im in enumerate(ims):
        s.paste(im.resize((w, h)), ((i % cols) * (w + 6), (i // cols) * (h + 6)))
    s.save(out, quality=88)


def legend(out, map_png, log, title):
    m = Image.open(map_png).convert("RGB")
    rows = []
    for line in open(log):
        if line.startswith("legend "):
            _, kid, r, g, b = line.split()
            rows.append((kid, (int(r), int(g), int(b))))
    rows.sort()
    f = font(17)
    w = 300
    s = Image.new("RGB", (m.width + w, m.height), (24, 24, 24))
    s.paste(tag(m, title, 20), (0, 0))
    d = ImageDraw.Draw(s)
    y = 16
    for kid, col in rows:
        d.ellipse((m.width + 16, y + 3, m.width + 32, y + 19), fill=col, outline=(200, 200, 200))
        d.text((m.width + 42, y), kid, font=f, fill=(235, 235, 235))
        y += 26
    s.save(out, quality=88)


if __name__ == "__main__":
    mode = sys.argv[1]
    if mode == "legend":
        legend(sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5])
    elif mode == "pair":
        pair(sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5] if len(sys.argv) > 5 else "")
    else:
        sheet(sys.argv[2], int(sys.argv[3]), sys.argv[4:])
