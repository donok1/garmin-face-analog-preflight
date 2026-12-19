#!/usr/bin/env python3
"""Generate crisp 1-bit BMFont (.fnt + .png) fonts for Dok Analog (MIP).

FreeType's monochrome hinted rasteriser (PIL fontmode "1") snaps every stem to
the pixel grid, so glyphs have no grey fringe on the 64-colour MIP panel.
Only the characters the face actually draws are included.

Usage: python3 -I make_fonts.py <RobotoCondensed-Regular.ttf> <out_dir> [set]
       set: dokanalog (default), preflight or pilot
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFont

# Font sets: (resource name, pixel size, characters)
SETS = {
    "dokanalog": [
        ("value21", 21, "0123456789:-h°"),
        ("value19", 19, "0123456789:-h°"),
        ("value17", 17, "0123456789:-h°"),
        ("value15", 15, "0123456789:-h°"),
        ("utc28", 28, "0123456789:-"),
    ],
    "preflight": [
        ("utc28", 28, "0123456789:-"),
        ("count40", 40, "0123456789:+-d"),
        ("count34", 34, "0123456789:+-d"),
    ],
    # Dok Pilot also uses both sets above; only its own font is here
    "pilot": [
        ("day18", 18, " 0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"),
    ],
}


def make(ttf, out_dir, name, size, chars):
    font = ImageFont.truetype(ttf, size)
    ascent, descent = font.getmetrics()
    pad = size  # generous margin so no glyph is clipped while measuring

    # Render each glyph alone (origin = top of the line) and trim to its ink
    glyphs = []
    for ch in chars:
        cell = Image.new("L", (size * 3, (ascent + descent) + 2 * pad), 0)
        d = ImageDraw.Draw(cell)
        d.fontmode = "1"  # no anti-aliasing: pure 0/255 pixels
        d.text((pad, pad), ch, fill=255, font=font)
        box = cell.getbbox() or (pad, pad, pad + 1, pad + 1)  # space: no ink
        ink = cell.crop(box)
        glyphs.append([ch, box[0] - pad, box[1] - pad, ink, round(font.getlength(ch))])

    # Hinting flattens the colon dots and hyphen to 1 px rows. Rebuild them as
    # solid blocks as thick as the digit stems so they match on the panel.
    one = next(g[3] for g in glyphs if g[0] == "1")
    mid = [one.getpixel((x, one.height // 2)) for x in range(one.width)]
    stem = max(sum(1 for v in mid if v), 1)
    for g in glyphs:
        ch, l, t, ink, adv = g
        if ch == ":":
            new = Image.new("L", (stem, ink.height), 0)
            new.paste(255, (0, 0, stem, stem))
            new.paste(255, (0, ink.height - stem, stem, ink.height))
            g[1] = (adv - stem) // 2
            g[3] = new
        elif ch == "-":
            new = Image.new("L", (ink.width, stem), 255)
            g[2] = t + (ink.height - stem + 1) // 2
            g[3] = new

    # Single-row atlas with 1 px spacing
    atlas_w = sum(g[3].width + 1 for g in glyphs) + 1
    atlas_h = max(g[3].height for g in glyphs) + 2
    img = Image.new("L", (atlas_w, atlas_h), 0)

    lines = []
    x = 1
    for ch, l, t, ink, adv in glyphs:
        w, h = ink.size
        img.paste(ink, (x, 1))
        lines.append(
            f"char id={ord(ch):<4} x={x:<5} y=1     width={w:<5} height={h:<5} "
            f"xoffset={l:<5} yoffset={t:<5} xadvance={adv:<5} page=0  chnl=15")
        x += w + 1

    png = f"{name}.png"
    img.save(os.path.join(out_dir, png))
    with open(os.path.join(out_dir, f"{name}.fnt"), "w") as f:
        f.write(f'info face="RobotoCondensed" size={size} bold=0 italic=0 charset="" unicode=1 '
                'stretchH=100 smooth=0 aa=1 padding=0,0,0,0 spacing=1,1 outline=0\n')
        f.write(f"common lineHeight={ascent + descent} base={ascent} scaleW={atlas_w} "
                f"scaleH={atlas_h} pages=1 packed=0 alphaChnl=1 redChnl=0 greenChnl=0 blueChnl=0\n")
        f.write(f'page id=0 file="{png}"\n')
        f.write(f"chars count={len(glyphs)}\n")
        f.write("\n".join(lines) + "\n")


def main():
    ttf, out_dir = sys.argv[1], sys.argv[2]
    fonts = SETS[sys.argv[3] if len(sys.argv) > 3 else "dokanalog"]
    os.makedirs(out_dir, exist_ok=True)
    for name, size, chars in fonts:
        make(ttf, out_dir, name, size, chars)
        print("wrote", name)


if __name__ == "__main__":
    main()
