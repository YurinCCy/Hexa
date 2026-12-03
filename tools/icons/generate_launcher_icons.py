"""Generate Hexa's raster launcher assets with Pillow."""

from json import loads
from math import cos, pi, sin
from pathlib import Path

from PIL import Image, ImageDraw


ROOT = Path(__file__).resolve().parents[2]
ANDROID = ROOT / 'android/app/src/main/res'
IOS = ROOT / 'ios/Runner/Assets.xcassets/AppIcon.appiconset'
BACKGROUND = '#48588B'
MASTER = 1024
RING_SCALE = 0.85


def icon(*, rounded):
    image = Image.new('RGBA' if rounded else 'RGB', (MASTER, MASTER),
                      (0, 0, 0, 0) if rounded else BACKGROUND)
    canvas = ImageDraw.Draw(image)
    if rounded:
        canvas.rounded_rectangle((35, 35, MASTER - 36, MASTER - 36),
                                 radius=202, fill=BACKGROUND)

    center = MASTER / 2
    radius = MASTER * 0.273 * RING_SCALE
    points = [(round(center + radius * sin(i * pi / 3)),
               round(center - radius * cos(i * pi / 3))) for i in range(6)]
    thickness = round(MASTER * 0.058 * RING_SCALE)
    canvas.line(points + points[:1], fill='white', width=thickness)
    for x, y in points:
        half = thickness / 2
        canvas.ellipse((x - half, y - half, x + half, y + half), fill='white')
    return image


def main():
    legacy = icon(rounded=True)
    for density, pixels in [('mdpi', 48), ('hdpi', 72), ('xhdpi', 96),
                            ('xxhdpi', 144), ('xxxhdpi', 192)]:
        path = ANDROID / f'mipmap-{density}' / 'ic_launcher.png'
        legacy.resize((pixels, pixels), Image.Resampling.LANCZOS).save(path)

    ios = icon(rounded=False)
    for item in loads((IOS / 'Contents.json').read_text(encoding='utf-8'))['images']:
        pixels = round(float(item['size'].split('x')[0]) * int(item['scale'][:-1]))
        ios.resize((pixels, pixels), Image.Resampling.LANCZOS).save(IOS / item['filename'])


if __name__ == '__main__':
    main()
