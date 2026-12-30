"""生成琥珀 App 图标：深棕底上一滴发光的琥珀，里面封着一片叶子和气泡。
依赖：pillow + numpy（pip install pillow numpy）。在 app/ 目录下运行：python tool/make_icon.py
输出：
  mipmap-*/ic_launcher.png            传统方形全出血（48/72/96/144/192）
  mipmap-*/ic_launcher_foreground.png 自适应图标前景（108dp 画布，透明底）
  mipmap-anydpi-v26/ic_launcher.xml   自适应图标定义
  values/ic_launcher_background.xml   背景色
"""
import os
import math
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

RES = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'android', 'app', 'src', 'main', 'res')
SS = 2  # 超采样倍数


def hexrgb(h):
    h = h.lstrip('#')
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def gradient_stops(stops, t):
    """stops: [(pos, rgb), ...] 已按 pos 升序"""
    if t <= stops[0][0]:
        return stops[0][1]
    for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
        if t <= p1:
            k = (t - p0) / max(p1 - p0, 1e-9)
            return lerp(c0, c1, k)
    return stops[-1][1]


def linear_gradient(size, c0, c1, angle_deg=135):
    """对角线性渐变 (RGB)"""
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    a = math.radians(angle_deg)
    proj = xx * math.cos(a) + yy * math.sin(a)
    proj = (proj - proj.min()) / (proj.max() - proj.min())
    c0, c1 = np.array(c0, np.float32), np.array(c1, np.float32)
    out = c0[None, None, :] * (1 - proj[..., None]) + c1[None, None, :] * proj[..., None]
    return out


def radial_field(size, cx, cy, rx, ry):
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    d = np.sqrt(((xx - cx) / rx) ** 2 + ((yy - cy) / ry) ** 2)
    return np.clip(d, 0, 1)


def radial_rgb(size, cx, cy, rx, ry, stops):
    d = radial_field(size, cx, cy, rx, ry)
    out = np.zeros((size, size, 3), np.float32)
    # 预先按 256 级量化 stops 查表
    lut = np.array([gradient_stops(stops, i / 255.0) for i in range(256)], np.float32)
    idx = (d * 255).astype(np.int32)
    return lut[idx]


def to_img(arr):
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), 'RGB').convert('RGBA')


def soft_shape_mask(size, draw_fn, blur=0):
    """在 L 模式上画形状，返回带软边的 mask"""
    m = Image.new('L', (size, size), 0)
    draw_fn(ImageDraw.Draw(m))
    if blur:
        m = m.filter(ImageFilter.GaussianBlur(blur))
    return m


def ellipse_mask(size, box, blur=0):
    return soft_shape_mask(size, lambda d: d.ellipse(box, fill=255), blur)


def compose(base, layer_rgba, mask):
    layer = layer_rgba.copy()
    layer.putalpha(Image.composite(layer.getchannel('A'), Image.new('L', layer.size, 0), mask))
    return Image.alpha_composite(base, layer)


def render_master(size):
    s = size * SS
    # ---------- 背景：对角深棕渐变 ----------
    bg = to_img(linear_gradient(s, hexrgb('#3F2612'), hexrgb('#1B110A'), 120))
    # 琥珀后面的暖光
    glow_mask = ellipse_mask(s, (s * 0.08, s * 0.10, s * 0.92, s * 0.94), blur=s * 0.09)
    glow = to_img(np.zeros((s, s, 3), np.float32) + np.array(hexrgb('#8C4D17'), np.float32))
    glow.putalpha(glow_mask.point(lambda v: int(v * 0.55)))
    bg = Image.alpha_composite(bg, glow)

    # ---------- 琥珀滴（略高、底部略宽）----------
    cx, cy = s * 0.5, s * 0.505
    rx, ry = s * 0.345, s * 0.37
    drop_box = (cx - rx, cy - ry, cx + rx, cy + ry)
    drop_mask = ellipse_mask(s, drop_box, blur=s * 0.004)

    # 内部径向渐变：左上高光 → 边缘深
    stops = [
        (0.0, hexrgb('#FFF0B8')),
        (0.22, hexrgb('#FFD466')),
        (0.55, hexrgb('#F5A62E')),
        (0.82, hexrgb('#DE7E1C')),
        (1.0, hexrgb('#B95612')),
    ]
    drop_rgb = radial_rgb(s, cx - rx * 0.30, cy - ry * 0.36, rx * 1.22, ry * 1.22, stops)
    drop = to_img(drop_rgb)
    img = compose(bg, drop, drop_mask)

    # 边缘透光（琥珀打磨后的亮边）：外圈减去腐蚀后的内圈
    inner = ellipse_mask(s, (drop_box[0] + s * 0.035, drop_box[1] + s * 0.035, drop_box[2] - s * 0.035, drop_box[3] - s * 0.035), blur=s * 0.012)
    rim = Image.composite(Image.new('L', (s, s), 255), Image.new('L', (s, s), 0), drop_mask)
    rim = Image.composite(Image.new('L', (s, s), 0), rim, inner)
    rim = rim.filter(ImageFilter.GaussianBlur(s * 0.006)).point(lambda v: int(v * 0.85))
    rim_layer = to_img(np.zeros((s, s, 3), np.float32) + np.array(hexrgb('#FFDF8C'), np.float32))
    img = Image.alpha_composite(img, _masked(rim_layer, rim))

    # 玻璃质感的斜向光带
    for offset, alpha, width in ((-0.02, 0.10, 0.07), (0.16, 0.06, 0.05)):
        band = Image.new('L', (s, s), 0)
        d = ImageDraw.Draw(band)
        x0 = cx + rx * offset
        d.polygon([(x0 - s * width, 0), (x0 + s * width, 0), (x0 + s * width - s * 0.35, s), (x0 - s * width - s * 0.35, s)], fill=int(255 * alpha))
        band = band.filter(ImageFilter.GaussianBlur(s * 0.012))
        band = Image.composite(band, Image.new('L', (s, s), 0), drop_mask)
        img = Image.alpha_composite(img, _masked(to_img(np.zeros((s, s, 3), np.float32) + 255), band))

    # ---------- 内含物：一片叶子（右下）----------
    lw, lh = s * 0.062, s * 0.165
    lx, ly = cx + rx * 0.30, cy + ry * 0.20
    leaf_box = (lx - lw, ly - lh, lx + lw, ly + lh)
    # 叶子的软阴影先落在琥珀里
    sh = Image.new('L', (s, s), 0)
    ImageDraw.Draw(sh).ellipse((leaf_box[0] + s * 0.014, leaf_box[1] + s * 0.022, leaf_box[2] + s * 0.014, leaf_box[3] + s * 0.022), fill=95)
    sh = sh.rotate(-28, center=(lx, ly), resample=Image.BICUBIC).filter(ImageFilter.GaussianBlur(s * 0.014))
    sh = Image.composite(sh, Image.new('L', (s, s), 0), drop_mask)
    img = Image.alpha_composite(img, _masked(to_img(np.zeros((s, s, 3), np.float32) + np.array([60, 30, 5], np.float32)), sh))
    leaf = Image.new('RGBA', (s, s), (0, 0, 0, 0))
    ld = ImageDraw.Draw(leaf)
    ld.ellipse(leaf_box, fill=(74, 36, 6, 235))
    # 主脉
    ld.line([(lx, ly - lh * 0.92), (lx, ly + lh * 0.92)], fill=(150, 82, 22, 230), width=int(s * 0.008))
    # 侧脉
    for k in (-0.6, -0.3, 0.0, 0.3, 0.6):
        y0 = ly + lh * k
        for sign in (-1, 1):
            ld.line([(lx, y0), (lx + sign * lw * 0.72, y0 - lh * 0.12)], fill=(150, 82, 22, 200), width=int(s * 0.005))
    leaf = leaf.rotate(-28, center=(lx, ly), resample=Image.BICUBIC).filter(ImageFilter.GaussianBlur(s * 0.003))
    leaf.putalpha(Image.composite(leaf.getchannel('A'), Image.new('L', (s, s), 0), drop_mask))
    img = Image.alpha_composite(img, leaf)

    # ---------- 气泡 ----------
    for bx, by, br in ((cx - rx * 0.42, cy + ry * 0.18, s * 0.022), (cx - rx * 0.22, cy + ry * 0.42, s * 0.014), (cx + rx * 0.5, cy - ry * 0.3, s * 0.012)):
        bub = Image.new('RGBA', (s, s), (0, 0, 0, 0))
        bd = ImageDraw.Draw(bub)
        bd.ellipse((bx - br, by - br, bx + br, by + br), fill=(255, 236, 180, 90), outline=(255, 250, 230, 220), width=max(1, int(s * 0.003)))
        bd.ellipse((bx - br * 0.45, by - br * 0.55, bx - br * 0.05, by - br * 0.15), fill=(255, 255, 255, 230))
        bub = bub.filter(ImageFilter.GaussianBlur(s * 0.0015))
        bub.putalpha(Image.composite(bub.getchannel('A'), Image.new('L', (s, s), 0), drop_mask))
        img = Image.alpha_composite(img, bub)

    # ---------- 高光 ----------
    hl = Image.new('L', (s, s), 0)
    hd = ImageDraw.Draw(hl)
    hx, hy = cx - rx * 0.38, cy - ry * 0.50
    hd.ellipse((hx - s * 0.13, hy - s * 0.055, hx + s * 0.13, hy + s * 0.055), fill=215)
    hl = hl.rotate(-32, center=(hx, hy), resample=Image.BICUBIC).filter(ImageFilter.GaussianBlur(s * 0.01))
    hl = Image.composite(hl, Image.new('L', (s, s), 0), drop_mask)
    img = Image.alpha_composite(img, _masked(to_img(np.zeros((s, s, 3), np.float32) + 255), hl))
    # 小亮点
    hl2 = Image.new('L', (s, s), 0)
    ImageDraw.Draw(hl2).ellipse((hx + s * 0.09, hy - s * 0.03, hx + s * 0.14, hy + s * 0.02), fill=235)
    hl2 = hl2.filter(ImageFilter.GaussianBlur(s * 0.004))
    hl2 = Image.composite(hl2, Image.new('L', (s, s), 0), drop_mask)
    img = Image.alpha_composite(img, _masked(to_img(np.zeros((s, s, 3), np.float32) + 255), hl2))

    # 底部反射弧
    arc = Image.new('L', (s, s), 0)
    ImageDraw.Draw(arc).arc((drop_box[0] + s * 0.05, drop_box[1] + s * 0.05, drop_box[2] - s * 0.05, drop_box[3] - s * 0.05), 20, 110, fill=110, width=int(s * 0.012))
    arc = arc.filter(ImageFilter.GaussianBlur(s * 0.008))
    arc = Image.composite(arc, Image.new('L', (s, s), 0), drop_mask)
    img = Image.alpha_composite(img, _masked(to_img(np.zeros((s, s, 3), np.float32) + np.array([255, 214, 140], np.float32)), arc))

    return img.resize((size, size), Image.LANCZOS)


def _masked(layer, mask):
    l = layer.copy()
    a = Image.composite(l.getchannel('A'), Image.new('L', l.size, 0), mask)
    l.putalpha(a)
    return l


def render_foreground(master):
    """自适应图标前景：108dp 画布透明底，琥珀滴占中间安全区（约 60%）"""
    s = master.size[0]
    canvas = Image.new('RGBA', (s, s), (0, 0, 0, 0))
    cx, cy = s * 0.5, s * 0.505
    rx, ry = s * 0.345, s * 0.37
    mask = ellipse_mask(s, (cx - rx, cy - ry, cx + rx, cy + ry), blur=s * 0.002)
    # 光晕（透明画布上淡淡的暖光）
    glow_mask = ellipse_mask(s, (s * 0.16, s * 0.18, s * 0.84, s * 0.86), blur=s * 0.07)
    glow = to_img(np.zeros((s, s, 3), np.float32) + np.array(hexrgb('#C9772A'), np.float32))
    glow.putalpha(glow_mask.point(lambda v: int(v * 0.45)))
    canvas = Image.alpha_composite(canvas, glow)
    drop_only = master.copy()
    drop_only.putalpha(Image.composite(drop_only.getchannel('A'), Image.new('L', (s, s), 0), mask))
    # 缩放到安全区：drop 直径 ~ 0.69*s → 目标 ~ 0.54*s
    scale = 0.54 / 0.69
    new = drop_only.resize((int(s * scale), int(s * scale)), Image.LANCZOS)
    ox = (s - new.size[0]) // 2
    oy = (s - new.size[1]) // 2
    canvas.alpha_composite(new, (ox, oy))
    return canvas


def main():
    legacy = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192}
    fg_sizes = {'mdpi': 108, 'hdpi': 162, 'xhdpi': 216, 'xxhdpi': 324, 'xxxhdpi': 432}
    master = render_master(1024)
    fg_master = render_foreground(master)
    for dpi, px in legacy.items():
        d = os.path.join(RES, f'mipmap-{dpi}')
        master.resize((px, px), Image.LANCZOS).save(os.path.join(d, 'ic_launcher.png'), optimize=True)
    for dpi, px in fg_sizes.items():
        d = os.path.join(RES, f'mipmap-{dpi}')
        fg_master.resize((px, px), Image.LANCZOS).save(os.path.join(d, 'ic_launcher_foreground.png'), optimize=True)
    anydpi = os.path.join(RES, 'mipmap-anydpi-v26')
    os.makedirs(anydpi, exist_ok=True)
    xml = ('<?xml version="1.0" encoding="utf-8"?>\n'
           '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
           '    <background android:drawable="@color/ic_launcher_background"/>\n'
           '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
           '</adaptive-icon>\n')
    for name in ('ic_launcher.xml', 'ic_launcher_round.xml'):
        with open(os.path.join(anydpi, name), 'w', encoding='utf-8') as f:
            f.write(xml)
    with open(os.path.join(RES, 'values', 'ic_launcher_background.xml'), 'w', encoding='utf-8') as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n<resources>\n    <color name="ic_launcher_background">#2A1A0E</color>\n</resources>\n')
    print('icons written')


if __name__ == '__main__':
    main()
