"""Draw Forever Fitness's logo, banner and in-game icon.

Emblem: a tilted orange dumbbell with a soft glow, the universal "workout" sign,
bold enough to read at 64x64 on the minimap.

Needs Pillow and the wow-addon skill's make_brand_assets.py.
Run: python tools/make_art.py
"""
import math
import os
import sys

sys.path.insert(0, os.path.expanduser("~/.claude/skills/wow-addon/scripts"))
import make_brand_assets as mba  # noqa: E402
from PIL import Image, ImageDraw  # noqa: E402

REPO = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
ANGLE = -35  # degrees; the dumbbell rises to the right


def rotated(points, cx, cy, deg):
    a = math.radians(deg)
    ca, sa = math.cos(a), math.sin(a)
    return [(cx + (x - cx) * ca - (y - cy) * sa, cy + (x - cx) * sa + (y - cy) * ca) for x, y in points]


def rect(cx, cy, w, h):
    return [(cx - w / 2, cy - h / 2), (cx + w / 2, cy - h / 2), (cx + w / 2, cy + h / 2), (cx - w / 2, cy + h / 2)]


def dumbbell_shapes(W):
    """Polygons (unrotated, centred) for the bar, inner plates and outer plates."""
    c = W / 2
    shapes = [rect(c, c, W * 0.62, W * 0.075)]                     # bar
    for side in (-1, 1):
        shapes.append(rect(c + side * W * 0.215, c, W * 0.085, W * 0.46))  # big plates
        shapes.append(rect(c + side * W * 0.305, c, W * 0.07, W * 0.33))   # small plates
        shapes.append(rect(c + side * W * 0.37, c, W * 0.05, W * 0.11))    # collars
    return [rotated(s, c, c, ANGLE) for s in shapes]


def draw_emblem(img, title):
    W = img.size[0]
    shapes = dumbbell_shapes(W)

    def paint(d, fill=255):
        for s in shapes:
            d.polygon(s, fill=fill)

    mba.glow(img, lambda d: paint(d, 170), (255, 150, 30), 50)
    fill = mba.vgradient((W, W), mba.ACCENT_TOP, mba.ACCENT_BOTTOM)
    mask = Image.new("L", (W, W), 0)
    paint(ImageDraw.Draw(mask))
    img.paste(fill, (0, 0), mask)
    # A thin dark seam between plates keeps the shape readable when small.
    d = ImageDraw.Draw(img)
    for s in shapes[1:]:
        d.polygon(s, outline=(60, 28, 6, 255), width=max(2, W // 200))


mba.draw_emblem = draw_emblem

if __name__ == "__main__":
    logo = mba.make_logo("Forever Fitness")
    logo.save(os.path.join(REPO, "assets", "logo.png"))
    logo.resize((64, 64), Image.LANCZOS).save(os.path.join(REPO, "media", "icon.tga"))
    logo.resize((256, 256), Image.LANCZOS).save(os.path.join(REPO, "assets", "icon-preview.png"))
    banner = mba.make_banner(logo, "Forever Fitness", "Eat, fly, quest, die... then move.", "Fitness")
    banner.save(os.path.join(REPO, "assets", "banner.png"))
    print("wrote assets/logo.png, assets/banner.png, media/icon.tga")
