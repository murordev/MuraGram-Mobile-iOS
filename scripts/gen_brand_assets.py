#!/usr/bin/env python3
"""Генерация иконок приложения и брендовых ассетов MuraGram.

Источник: resources/AppIcons/muragram_icon_source.png (квадратная картинка).

Что создаётся:
  resources/AppIcons/Icon*.png        — иконки приложения (непрозрачные, iOS 5-10)
  resources/Assets/MuraGram__Card.png — синяя карточка со скруглёнными углами (сплэш)
  resources/Assets/MuraGram__Logo.png — логотип с прозрачным фоном (QR, «О приложении»)
"""
import os
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "resources", "AppIcons", "muragram_icon_source.png")
ICONS_DIR = os.path.join(ROOT, "resources", "AppIcons")
ASSETS_DIR = os.path.join(ROOT, "resources", "Assets")

# (имя файла, размер в пикселях)
ICONS = [
    ("Icon.png", 57),
    ("Icon@2x.png", 114),
    ("Icon-60@2x.png", 120),
    ("Icon-60@3x.png", 180),
    ("Icon-72.png", 72),
    ("Icon-72@2x.png", 144),
    ("Icon-76.png", 76),
    ("Icon-76@2x.png", 152),
]

# (суффикс, масштаб) — базовая точка 200pt для карточки и 32pt для логотипа
CARD_BASE = 200
LOGO_BASE = 32
SCALES = [("", 1), ("@2x", 2), ("@3x", 3)]


def load_source() -> Image.Image:
    im = Image.open(SRC)
    im.load()
    im = im.convert("RGB")
    w, h = im.size
    side = min(w, h)
    if w != h:
        left = (w - side) // 2
        top = (h - side) // 2
        im = im.crop((left, top, left + side, top + side))
    return im


RED_TOP = (236, 68, 62)
RED_BOT = (204, 42, 38)


def extract_foreground(src: Image.Image) -> Image.Image:
    """Извлекает логотип с прозрачным фоном без цветовой каймы от исходного фона."""
    bg = src.getpixel((5, 5))
    rim = 70.0
    rgba = src.convert("RGBA")
    px = rgba.load()
    w, h = rgba.size
    for y in range(h):
        for x in range(w):
            r, g, b, _ = px[x, y]
            dr, dg, db = r - bg[0], g - bg[1], b - bg[2]
            dist = (dr * dr + dg * dg + db * db) ** 0.5
            a = 0.0 if dist <= 8.0 else (1.0 if dist >= rim else (dist - 8.0) / (rim - 8.0))
            if a <= 0.0:
                px[x, y] = (0, 0, 0, 0)
                continue
            lum = 0.299 * r + 0.587 * g + 0.114 * b
            if a >= 0.999:
                # Сохраняем исходный цвет, но убираем остаточную синюю/фоновую примесь на светлых/тёмных деталях
                px[x, y] = (r, g, b, 255)
            else:
                fg = (252, 252, 252) if lum > 135 else (14, 14, 14)
                px[x, y] = (fg[0], fg[1], fg[2], int(round(a * 255)))
    return rgba


def make_red_square(fg: Image.Image) -> Image.Image:
    w, h = fg.size
    bg = Image.new("RGBA", (w, h), RED_TOP + (255,))
    px = bg.load()
    for y in range(h):
        t = y / max(1, h - 1)
        rc = int(round(RED_TOP[0] * (1 - t) + RED_BOT[0] * t))
        gc = int(round(RED_TOP[1] * (1 - t) + RED_BOT[1] * t))
        bc = int(round(RED_TOP[2] * (1 - t) + RED_BOT[2] * t))
        for x in range(w):
            px[x, y] = (rc, gc, bc, 255)
    bg.alpha_composite(fg)
    return bg.convert("RGB")


def make_icons(red_src: Image.Image) -> None:
    for name, size in ICONS:
        out = red_src.resize((size, size), Image.LANCZOS)
        out.save(os.path.join(ICONS_DIR, name), "PNG")
        print("icon ", name, out.size)


def make_card(red_src: Image.Image) -> None:
    """Красная круглая карточка со скруглённым в ноль кругом и прозрачным фоном (сплэш)."""
    from PIL import ImageDraw
    for suffix, scale in SCALES:
        size = CARD_BASE * scale
        img = red_src.resize((size, size), Image.LANCZOS).convert("RGBA")
        mask = Image.new("L", (size, size), 0)
        d = ImageDraw.Draw(mask)
        d.ellipse([0, 0, size - 1, size - 1], fill=255)
        img.putalpha(mask)
        name = "MuraGram__Card%s.png" % suffix
        img.save(os.path.join(ASSETS_DIR, name), "PNG")
        print("card ", name, img.size)


def make_logo(fg: Image.Image) -> None:
    for suffix, scale in SCALES:
        size = LOGO_BASE * scale
        out = fg.resize((size, size), Image.LANCZOS)
        name = "MuraGram__Logo%s.png" % suffix
        out.save(os.path.join(ASSETS_DIR, name), "PNG")
        print("logo ", name, out.size)


def main() -> None:
    os.makedirs(ICONS_DIR, exist_ok=True)
    os.makedirs(ASSETS_DIR, exist_ok=True)
    src = load_source()
    fg = extract_foreground(src)
    red_src = make_red_square(fg)
    red_src.save(SRC, "PNG")
    make_icons(red_src)
    make_card(red_src)
    make_logo(fg)


if __name__ == "__main__":
    main()
