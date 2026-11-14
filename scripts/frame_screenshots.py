"""Frames raw popover renders for the README: popover background, 16 pt rounded corners, hairline
edge, soft shadow, gentle gradient. All outputs share one canvas height (popover centred) so the
scenes line up side by side. Usage: frame_screenshots.py <raw dir> <out dir> (needs Pillow)."""
import sys, os
from PIL import Image, ImageDraw, ImageFilter

raw_dir, out_dir = sys.argv[1], sys.argv[2]
THEMES = {
    "light": dict(card=(246, 246, 248, 255), border=(0, 0, 0, 26), shadow=(30, 40, 80, 70),
                  bg=((220, 230, 247), (243, 233, 247))),
    "dark": dict(card=(40, 40, 46, 255), border=(255, 255, 255, 30), shadow=(0, 0, 0, 150),
                 bg=((21, 22, 30), (44, 34, 60))),
}
RADIUS, PAD, SHADOW_BLUR, SHADOW_Y = 32, 150, 46, 26  # px at 2x (radius 16 pt like the popover)

def gradient(size, a, b):
    w, h = size
    base = Image.new("RGB", size, a)
    top = Image.new("RGB", size, b)
    mask = Image.new("L", size)
    md = mask.load()
    for y in range(h):
        for x in range(0, w, 4):
            v = int(255 * ((x / w) * 0.45 + (y / h) * 0.55))
            for dx in range(4):
                if x + dx < w: md[x + dx, y] = v
    return Image.composite(top, base, mask).convert("RGBA")

def rounded_mask(size, radius):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, size[0] - 1, size[1] - 1], radius=radius, fill=255)
    return m

names = sorted(n for n in os.listdir(raw_dir) if n.endswith(".png"))
CANVAS_H = max(Image.open(os.path.join(raw_dir, n)).size[1] for n in names) + PAD * 2
for name in names:
    theme = THEMES["dark" if name.endswith("-dark.png") else "light"]
    content = Image.open(os.path.join(raw_dir, name)).convert("RGBA")
    w, h = content.size
    # Card: popover background + content, clipped to rounded corners, hairline edge.
    card = Image.new("RGBA", (w, h), theme["card"])
    card.alpha_composite(content)
    mask = rounded_mask((w, h), RADIUS)
    card.putalpha(mask)
    edge = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    ImageDraw.Draw(edge).rounded_rectangle([0, 0, w - 1, h - 1], radius=RADIUS, outline=theme["border"], width=2)
    card.alpha_composite(edge)
    # Canvas with gradient and soft shadow.
    W, H = w + PAD * 2, CANVAS_H
    top = (H - h) // 2
    canvas = gradient((W, H), *theme["bg"])
    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle([PAD, top + SHADOW_Y, PAD + w, top + h + SHADOW_Y], radius=RADIUS, fill=theme["shadow"])
    shadow = shadow.filter(ImageFilter.GaussianBlur(SHADOW_BLUR))
    canvas.alpha_composite(shadow)
    canvas.alpha_composite(card, (PAD, top))
    out = os.path.join(out_dir, name)
    canvas.convert("RGB").save(out, optimize=True)
    print(out, canvas.size, os.path.getsize(out) // 1024, "KB")
