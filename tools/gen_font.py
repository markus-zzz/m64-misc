#!/usr/bin/env python3
"""Generate the 16x16 OSD font as a binary and/or a PNG preview.

Usage: gen_font.py [--bin PATH] [--png PATH]
  --bin PATH  write the binary font to PATH
  --png PATH  write a PNG preview to PATH
At least one is required; an artefact whose option is omitted is not produced.

Format: 128 chars (ASCII 0..127), 16x16 bits each = 32 bytes/char.
Each row is 16 bits, big-endian, MSB = leftmost pixel.
In the final file the two 16-bit words of every 32-bit dword are swapped,
i.e. row 1 comes before row 0, row 3 before row 2, ...
"""
import argparse
import os

from PIL import Image, ImageDraw, ImageFont

FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"
SIZE = 18


def render_glyph(font, yoff, c):
    img = Image.new("1", (16, 16), 0)
    if 33 <= c < 127:
        d = ImageDraw.Draw(img)
        d.fontmode = "1"  # no anti-aliasing
        w = d.textlength(chr(c), font=font)
        d.text(((16 - w) / 2, yoff), chr(c), font=font, fill=1)
    return img


def glyph_rows(img):
    rows = []
    for y in range(16):
        v = 0
        for x in range(16):
            v = (v << 1) | (1 if img.getpixel((x, y)) else 0)
        rows.append(v)
    return rows


def main():
    ap = argparse.ArgumentParser(description="Generate the 16x16 OSD font.")
    ap.add_argument("--bin", metavar="PATH", help="output path for the binary font")
    ap.add_argument("--png", metavar="PATH", help="output path for the PNG preview")
    args = ap.parse_args()
    if not (args.bin or args.png):
        ap.error("specify at least one of --bin or --png")
    for path in (args.bin, args.png):
        if path:
            os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)

    font = ImageFont.truetype(FONT, SIZE)
    yoff = 1 - font.getbbox("A")[1]  # cap top at row 1

    out = bytearray()
    for c in range(128):
        rows = glyph_rows(render_glyph(font, yoff, c))
        # swap the 16-bit words of each 32-bit dword (row pairs)
        for i in range(0, 16, 2):
            out += rows[i + 1].to_bytes(2, "big")
            out += rows[i].to_bytes(2, "big")
    if args.bin:
        with open(args.bin, "wb") as f:
            f.write(out)

    if args.png:
        write_png(bytes(out), args.png)


def write_png(d, path):
    # PNG preview: undo the swap so glyphs appear upright
    cols, s, pad = 16, 4, 1
    n = len(d) // 32
    nrows = (n + cols - 1) // cols
    cw = 16 * s + pad
    img = Image.new("RGB", (cols * cw + pad, nrows * cw + pad), (60, 60, 60))
    px = img.load()
    for c in range(n):
        ox, oy = pad + (c % cols) * cw, pad + (c // cols) * cw
        for y in range(16):
            base = c * 32 + (y ^ 1) * 2  # y^1 undoes the row-pair swap
            v = int.from_bytes(d[base:base + 2], "big")
            for x in range(16):
                col = (255, 255, 255) if (v >> (15 - x)) & 1 else (0, 0, 0)
                for dy in range(s):
                    for dx in range(s):
                        px[ox + x * s + dx, oy + y * s + dy] = col
    img.save(path)


if __name__ == "__main__":
    main()
