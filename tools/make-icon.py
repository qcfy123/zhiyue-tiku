#!/usr/bin/env python3
"""智阅题库 App 图标生成器（无第三方素材，纯 Pillow 绘制）。

用法：python tools/make-icon.py
输出：icon/AppIcon-1024.png（RGB，无 alpha，App Store 要求）、icon/icon-180.png、
      icon/icon-192.png、icon/icon-512.png（网页 / PWA 用）
设计：蓝紫渐变底 + 白色「智」+ 橙色对勾徽标；超采样 2048 再缩放，保证小尺寸锐利。
"""
import os
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

S, OUT = 2048, 1024
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEST = os.path.join(HERE, "icon")
FONT_CANDIDATES = [
    "C:/Windows/Fonts/msyhbd.ttc",
    "/System/Library/Fonts/PingFang.ttc",
    "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc",
]


def font(size):
    for path in FONT_CANDIDATES:
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    raise SystemExit("找不到中文字体，请在 FONT_CANDIDATES 里补一个路径")


def background():
    c1, c2, c3 = (52, 78, 240), (126, 94, 255), (74, 52, 208)
    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32)
    t = (xx + yy) / (2 * S - 2)
    base = np.zeros((S, S, 3), np.float32)
    for i in range(3):
        base[..., i] = c1[i] + (c2[i] - c1[i]) * t
    v = np.clip((yy / S - 0.42) / 0.58, 0, 1)[..., None] ** 1.7
    for i in range(3):
        base[..., i] = base[..., i] * (1 - v[..., 0] * 0.6) + c3[i] * (v[..., 0] * 0.6)
    bg = Image.fromarray(base.clip(0, 255).astype(np.uint8), "RGB").convert("RGBA")
    glow = Image.new("L", (S, S), 0)
    ImageDraw.Draw(glow).ellipse([S * 0.12, S * 0.08, S * 0.88, S * 0.84], fill=52)
    glow = glow.filter(ImageFilter.GaussianBlur(S // 9))
    w = Image.new("RGBA", (S, S), (255, 255, 255, 0))
    w.putalpha(glow)
    return Image.alpha_composite(bg, w)


def drop_shadow(layer, blur, dy, color, alpha):
    mask = layer.getchannel("A").filter(ImageFilter.GaussianBlur(blur)).point(lambda v: int(v * alpha))
    sh = Image.new("RGBA", (S, S), color + (0,))
    sh.putalpha(mask)
    out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out.paste(sh, (0, dy))
    return out


def check_badge(img, cx, cy, r):
    sh = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(sh).ellipse([cx - r, cy - r + 16, cx + r, cy + r + 16], fill=(24, 18, 84, 120))
    img = Image.alpha_composite(img, sh.filter(ImageFilter.GaussianBlur(28)))
    b = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(b)
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(255, 173, 26, 255))
    d.ellipse([cx - r + 10, cy - r + 10, cx + r - 10, cy + r - 10], fill=(255, 191, 60, 255))
    img = Image.alpha_composite(img, b)
    c = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(c)
    w = int(r * 0.27)
    pts = [(cx - int(r * 0.46), cy + int(r * 0.05)),
           (cx - int(r * 0.10), cy + int(r * 0.40)),
           (cx + int(r * 0.50), cy - int(r * 0.33))]
    d.line(pts, fill=(255, 255, 255, 255), width=w, joint="curve")
    for p in (pts[0], pts[-1]):
        d.ellipse([p[0] - w // 2, p[1] - w // 2, p[0] + w // 2, p[1] + w // 2], fill=(255, 255, 255, 255))
    return Image.alpha_composite(img, c)


def build():
    bg = background()
    f = font(1060)
    glyph = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(glyph)
    box = d.textbbox((0, 0), "智", font=f)
    gw, gh = box[2] - box[0], box[3] - box[1]
    d.text(((S - gw) // 2 - box[0], (S - gh) // 2 - box[1] - int(S * 0.012)), "智", font=f, fill=(255, 255, 255, 255))
    bg = Image.alpha_composite(bg, drop_shadow(glyph, 32, 20, (18, 18, 90), 0.52))
    bg = Image.alpha_composite(bg, glyph)
    bg = check_badge(bg, int(S * 0.792), int(S * 0.782), 168)
    return bg.convert("RGB").resize((OUT, OUT), Image.LANCZOS)


def main():
    os.makedirs(DEST, exist_ok=True)
    icon = build()
    icon.save(os.path.join(DEST, "AppIcon-1024.png"), "PNG")
    for size in (180, 192, 512):
        icon.resize((size, size), Image.LANCZOS).save(os.path.join(DEST, "icon-%d.png" % size), "PNG")
    print("written to", DEST)


if __name__ == "__main__":
    main()
