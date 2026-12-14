"""Dionysus tvOS icon: back (stage + lamp), middle (the satyr with the theatre mask), front (the wordmark)."""
import sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageChops

STATUE = sys.argv[1]
OUT = sys.argv[2]
INK = (244, 239, 230)
PAGE = (10, 9, 8)
LAMP = (243, 217, 164)

def back(w, h):
    img = Image.new("RGB", (w, h), PAGE)
    # one soft pool of lamp light, behind where the statue stands
    pool = Image.new("L", (w, h), 0)
    d = ImageDraw.Draw(pool)
    cx, cy, rx, ry = int(w * 0.70), int(h * 0.62), int(w * 0.42), int(h * 0.62)
    d.ellipse((cx - rx, cy - ry, cx + rx, cy + ry), fill=34)
    pool = pool.filter(ImageFilter.GaussianBlur(w * 0.09))
    return Image.composite(Image.new("RGB", (w, h), LAMP), img, pool)

def statue_rgb(w, h):
    """The statue photo placed on a black canvas the size of the icon (its own backdrop is black)."""
    s = Image.open(STATUE).convert("RGB")
    r, g, b = s.split()
    s = Image.merge("RGB", (r, g.point(lambda v: int(v * 0.97)), b.point(lambda v: int(v * 0.9))))
    scale = (h * 1.08) / s.height
    s = s.resize((int(s.width * scale), int(s.height * scale)), Image.Resampling.LANCZOS)
    canvas = Image.new("RGB", (w, h), (0, 0, 0))
    canvas.paste(s, (int(w * 1.09 - s.width), int(h * 0.02)))
    return canvas

def with_statue(img, w, h):
    # lighten: the photo's black adds nothing, so there is no cut edge and every shadow in the marble stays
    return ImageChops.lighter(img, statue_rgb(w, h))

def front(w, h):
    layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    size = int(h * 0.128)
    font = ImageFont.truetype("/System/Library/Fonts/NewYork.ttf", size)
    try: font.set_variation_by_axes([600, size])
    except Exception: pass
    text, track = "DIONYSUS", size * 0.1
    x, y = int(w * 0.065), int(h * 0.5 - size * 0.62)
    for ch in text:
        d.text((x, y), ch, font=font, fill=INK + (255,))
        x += d.textlength(ch, font=font) + track
    # a thin lamp rule under it, the footlight
    d.rectangle((int(w * 0.065), int(y + size * 1.5), int(w * 0.065 + size * 1.4), int(y + size * 1.5 + max(2, h * 0.005))), fill=LAMP + (255,))
    return layer

for name, (w, h) in {"1x": (400, 240), "2x": (800, 480), "store": (1280, 768)}.items():
    bk = with_statue(back(w, h), w, h)
    bk.save(f"{OUT}/back-{name}.png")
    front(w, h).save(f"{OUT}/front-{name}.png")
    flat = bk.convert("RGBA"); flat.alpha_composite(front(w, h))
    flat.convert("RGB").save(f"{OUT}/flat-{name}.png")

# Top Shelf fallbacks (shown before the dynamic shelf loads): the same stage, wider
for name, (w, h) in {"shelf": (1920, 720), "shelf2x": (3840, 1440), "wide": (2320, 720), "wide2x": (4640, 1440)}.items():
    bg = back(w, h)
    sw = int(h * 1.6)
    piece = with_statue(bg.crop((w - sw, 0, w, h)), sw, h)
    bg.paste(piece, (w - sw, 0))
    flat = bg.convert("RGBA")
    fr = front(int(h * 1.6), h)
    flat.alpha_composite(fr, (int(w * 0.04), 0))
    flat.convert("RGB").save(f"{OUT}/{name}.png")
print("ok")
