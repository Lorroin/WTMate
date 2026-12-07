"""生成 WTMate 的 1024x1024 App 图标（RGB，无 alpha）"""
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

S = 1024

# ---- 对角三段渐变：indigo -> violet -> pink ----
stops = [
    (0.00, (92, 77, 235)),
    (0.52, (148, 79, 242)),
    (1.00, (242, 89, 158)),
]

yy, xx = np.mgrid[0:S, 0:S].astype(np.float32)
t = (xx + yy) / (2.0 * (S - 1))

r = np.zeros_like(t)
g = np.zeros_like(t)
b = np.zeros_like(t)

for i in range(len(stops) - 1):
    p0, c0 = stops[i]
    p1, c1 = stops[i + 1]
    m = (t >= p0) & (t <= p1)
    k = np.zeros_like(t)
    k[m] = (t[m] - p0) / (p1 - p0)
    for ch, arr in enumerate((r, g, b)):
        arr[m] = c0[ch] + (c1[ch] - c0[ch]) * k[m]

rgb = np.stack([r, g, b], axis=-1).clip(0, 255).astype(np.uint8)
img = Image.fromarray(rgb, mode="RGB").convert("RGBA")

# ---- 右下角柔和光斑，增加层次 ----
glow = Image.new("L", (S, S), 0)
gd = ImageDraw.Draw(glow)
gd.ellipse([420, 420, 1240, 1240], fill=90)
glow = glow.filter(ImageFilter.GaussianBlur(160))
white = Image.new("RGBA", (S, S), (255, 255, 255, 0))
white.putalpha(glow)
img = Image.alpha_composite(img, white)

d = ImageDraw.Draw(img, "RGBA")
W = (255, 255, 255, 255)

# ---- 下载托盘（圆角括号） ----
d.rounded_rectangle([262, 596, 762, 812], radius=64, outline=W, width=52)

# ---- 向下箭头：竖杆 + 三角头 ----
d.rounded_rectangle([486, 250, 538, 520], radius=26, fill=W)
d.polygon([(396, 458), (628, 458), (512, 592)], fill=W)
d.rounded_rectangle([468, 458, 556, 512], radius=0, fill=W)

out = img.convert("RGB")
path = r"C:\Users\Administrator\Documents\deepseek-harness\default-workspace\WTMate\Sources\Resources\Assets.xcassets\AppIcon.appiconset\AppIcon-1024.png"
out.save(path, "PNG", optimize=True)
print("saved", path, out.size)
