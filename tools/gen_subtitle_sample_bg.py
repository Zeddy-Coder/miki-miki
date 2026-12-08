#!/usr/bin/env python3
"""Draws assets/images/subtitle_sample_bg.jpg: the light landscape under the subtitle samples in the settings
(sky, sun, clouds, mountains, hills), laid out for a wide, low box. Needs Pillow.

    python3 tools/gen_subtitle_sample_bg.py assets/images/subtitle_sample_bg.jpg
"""
from PIL import Image, ImageDraw, ImageFilter
import math, random, sys
random.seed(11)
W, H = 2000, 400
im = Image.new('RGB', (W, H))
d = ImageDraw.Draw(im)
top, bot = (92, 150, 214), (236, 214, 176)
for y in range(H):
    t = min(1.0, y / (H * 0.70))
    d.line([(0, y), (W, y)], fill=tuple(int(top[i] + (bot[i] - top[i]) * t) for i in range(3)))
cx, cy, r = int(W * 0.76), int(H * 0.36), int(H * 0.13)
d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(255, 244, 214))
for x0 in (40, 430, 900, 1250, 1640):
    x = x0 + random.randint(-60, 60); y = random.randint(int(H * 0.06), int(H * 0.30))
    d.ellipse([x, y, x + random.randint(200, 380), y + random.randint(22, 38)], fill=(250, 250, 255))
for k, (base, col, amp, f) in enumerate([(0.68, (120, 140, 180), 0.24, 7), (0.86, (78, 120, 92), 0.12, 11), (0.98, (54, 98, 58), 0.06, 15)]):
    pts = [(0, H)]
    for x in range(0, W + 25, 25):
        u = x / W
        wave = 0.6 * math.sin(u * f + k) + 0.4 * math.sin(u * f * 2.3 + 1.7 * k)
        y = H * (base - amp * (0.5 + 0.5 * wave) - 0.015 * random.random())
        pts.append((x, y))
    pts.append((W, H))
    d.polygon(pts, fill=col)
im = im.filter(ImageFilter.GaussianBlur(3))
im.save(sys.argv[1], quality=86, optimize=True, progressive=True)
