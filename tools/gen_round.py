"""Draws the rounded-corner textures for the /ax window (AuctionX/Media):
    Round.tga        white filled circle (corner fill, slider thumb)
    Ring4..Ring12    white 1px ring, one per corner radius 4-12 px (stroke = 1 screen px at that radius)
    Shadow.tga       soft drop-shadow ring for the window (corner = 24 px, window edge at its middle)
    Gear.tga         white 8-tooth gear (Settings button in the /ax title bar)
Each is 64x64; Round.lua cuts it into four quadrants. Run: python tools/gen_round.py
"""
import math
import os

from PIL import Image

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "AuctionX", "Media")
S = 64  # texture size
SS = 8  # supersampling per axis for anti-aliasing


def draw(alpha_at):
    """alpha_at(d) -> 0..1 for distance d (texels) from the texture centre."""
    im = Image.new("RGBA", (S, S))
    px = im.load()
    c = S / 2
    for y in range(S):
        for x in range(S):
            acc = 0.0
            for sy in range(SS):
                for sx in range(SS):
                    d = math.hypot(x + (sx + 0.5) / SS - c, y + (sy + 0.5) / SS - c)
                    acc += alpha_at(d)
            px[x, y] = (255, 255, 255, round(255 * acc / (SS * SS)))
    return im


def gear():
    """White gear on transparent: 8 rounded-ish teeth, body ring, centre hole."""
    im = Image.new("RGBA", (S, S))
    px = im.load()
    c = S / 2
    teeth, r_out, r_body, r_hole = 8, 29.0, 21.0, 8.5
    for y in range(S):
        for x in range(S):
            acc = 0
            for sy in range(SS):
                for sx in range(SS):
                    dx, dy = x + (sx + 0.5) / SS - c, y + (sy + 0.5) / SS - c
                    d = math.hypot(dx, dy)
                    a = (math.atan2(dy, dx) * teeth / (2 * math.pi)) % 1  # position within one tooth period
                    tooth = abs(a - 0.5) < 0.22  # tooth spans ~44% of each period
                    outer = r_out if tooth else r_body
                    if r_hole <= d <= outer:
                        acc += 1
            px[x, y] = (255, 255, 255, round(255 * acc / (SS * SS)))
    return im


def save(im, name):
    im.save(os.path.join(OUT, name + ".tga"), compression=None)
    print("wrote", name)


if __name__ == "__main__":
    R = S / 2  # quadrant radius in texels; the quadrant is drawn r screen px wide
    save(draw(lambda d: 1.0 if d <= R else 0.0), "Round")
    for r in range(4, 13):
        stroke = R / r  # texels per screen px
        save(draw(lambda d, s=stroke: 1.0 if R - s <= d <= R else 0.0), "Ring%d" % r)

    def shadow(d):  # window edge at d = R/2, fades out to d = R
        if d < R / 2 or d > R:
            return 0.0
        t = 1 - (d - R / 2) / (R / 2)
        return 0.5 * t * t

    save(draw(shadow), "Shadow")
    save(gear(), "Gear")
