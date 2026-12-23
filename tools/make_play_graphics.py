"""Google Play icon and feature graphic from the repo's brand files.
python3 make_play_graphics.py <repo> <out>   (needs Pillow)"""
import sys
from PIL import Image, ImageDraw, ImageFont
repo, out = sys.argv[1:3]
mark = Image.open(f'{repo}/assets/brand/spinrack-mark-1024.png').convert('RGBA')
print('mark', mark.size, mark.getpixel((2, 2)), mark.getpixel((512, 40)))
mark.resize((512, 512), Image.LANCZOS).save(f'{out}/play-icon-512.png')
# 2x then down, so the type is smooth.
W, H, S = 1024, 500, 2
img = Image.new('RGB', (W * S, H * S), '#EFE4CC')
m = mark.resize((300 * S, 300 * S), Image.LANCZOS)
mask = Image.new('L', m.size, 0)
ImageDraw.Draw(mask).rounded_rectangle((0, 0, m.size[0] - 1, m.size[1] - 1), 66 * S, fill=255)
bg = Image.new('RGB', m.size, '#1B1720'); bg.paste(m, (0, 0), m)
img.paste(bg, (110 * S, 100 * S), mask)
d = ImageDraw.Draw(img)
f = lambda n: ImageFont.truetype(f'{repo}/assets/fonts/Sora-SemiBold.ttf', n * S)
d.text((460 * S, 238 * S), 'SpinRack', font=f(92), fill='#1B1720', anchor='ls')
d.text((464 * S, 300 * S), 'Read the comics you own,', font=f(30), fill='#5A4F45', anchor='ls')
d.text((464 * S, 342 * S), 'from your files or your server', font=f(30), fill='#5A4F45', anchor='ls')
img.resize((W, H), Image.LANCZOS).save(f'{out}/play-feature-1024x500.png')
