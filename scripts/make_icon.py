#!/usr/bin/env python3
"""Render TripLune's original app icon (1024x1024): a crescent moon over a dotted travel arc on a dusk gradient."""
import math, pathlib, sys
from PIL import Image, ImageDraw, ImageFilter

S = 1024
out = pathlib.Path(sys.argv[1])

def lerp(a, b, t): return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))

img = Image.new("RGB", (S, S))
top, mid, bottom = (32, 24, 84), (108, 92, 231), (255, 122, 89)
px = img.load()
for y in range(S):
    for x in range(S):
        t = (y * 0.8 + x * 0.2) / S
        c = lerp(top, mid, t / 0.6) if t < 0.6 else lerp(mid, bottom, (t - 0.6) / 0.4)
        px[x, y] = c

glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
g = ImageDraw.Draw(glow)
g.ellipse((300, 150, 880, 730), fill=(255, 220, 150, 90))
glow = glow.filter(ImageFilter.GaussianBlur(70))
img = Image.alpha_composite(img.convert("RGBA"), glow)

d = ImageDraw.Draw(img)
cx, cy, r = 512, 1080, 560
points = []
for i in range(18):
    a = math.radians(200 + i * 7.0)
    points.append((cx + r * math.cos(a), cy + r * math.sin(a), 12 if i % 3 == 0 else 7))
for x, y, rad in points:
    d.ellipse((x - rad, y - rad, x + rad, y + rad), fill=(255, 255, 255, 230))

moon = Image.new("RGBA", (S, S), (0, 0, 0, 0))
m = ImageDraw.Draw(moon)
m.ellipse((340, 200, 780, 640), fill=(255, 236, 190, 255))
cut = Image.new("L", (S, S), 0)
ImageDraw.Draw(cut).ellipse((450, 150, 860, 560), fill=255)
moon.putalpha(Image.composite(Image.new("L", (S, S), 0), moon.getchannel("A"), cut))
img = Image.alpha_composite(img, moon)

# paper plane at the end of the arc, pointing along the tangent
a = math.radians(200 + 18 * 7.0)
x, y = cx + r * math.cos(a), cy + r * math.sin(a)
tx, ty = -math.sin(a), math.cos(a)  # tangent direction (counter-clockwise)
nx, ny = -ty, tx
tip = (x + tx * 52, y + ty * 52)
left = (x - tx * 30 + nx * 30, y - ty * 30 + ny * 30)
right = (x - tx * 30 - nx * 30, y - ty * 30 - ny * 30)
mid = (x - tx * 12, y - ty * 12)
d = ImageDraw.Draw(img)
d.polygon([tip, left, mid], fill=(255, 255, 255, 255))
d.polygon([tip, mid, right], fill=(235, 230, 255, 255))
img.convert("RGB").save(out, "PNG")
print("wrote", out)
