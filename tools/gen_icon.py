"""Draws app/icon.ico (the desktop app's icon): a gold coin stamped "AX" on a dark tile.
    python tools/gen_icon.py
"""
import os

from PIL import Image, ImageDraw, ImageFont

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "app", "icon.ico")
S = 1024  # draw large, let ICO downscale


def draw():
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((32, 32, S - 32, S - 32), radius=200, fill=(20, 20, 24, 255), outline=(71, 71, 79, 255), width=24)
    c, r = S // 2, 330
    d.ellipse((c - r, c - r, c + r, c + r), fill=(176, 120, 20, 255))        # coin rim
    r2 = r - 46
    d.ellipse((c - r2, c - r2, c + r2, c + r2), fill=(255, 199, 51, 255))    # coin face
    font = ImageFont.truetype(r"C:\Windows\Fonts\segoeuib.ttf", 330)
    d.text((c, c + 10), "AX", font=font, fill=(20, 20, 24, 255), anchor="mm")
    return im


if __name__ == "__main__":
    draw().save(OUT, sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
    print("wrote", OUT)
