#!/usr/bin/env python3
"""Convert MiSTer scaler filter files to raw binary coefficient tables.

Output format (per filter): 64 phases, one 64-bit word per phase (512 bytes).
Each word holds the 40-bit coefficient word in bits 39:0, bits 63:40 are zero:

    bits 39:30  tap 0   (10-bit two's complement)
    bits 29:20  tap 1
    bits 19:10  tap 2
    bits  9:0   tap 3

This is the same 40-bit layout as rtl/coeffs.mem ({h0,h1,h2,h3}).

Byte order matches the MCU -> QSPI -> spi_slave load path, which sends file
bytes in order and assembles each 4-byte group big-endian into bus_wdata.
video_scaler.sv stores {bus_wdata[7:0], bus_wdata_prev} on the odd word, so
each 64-bit entry is written as two big-endian 32-bit words, low word first:

    bytes 0..3  bits 31:0   (big-endian)
    bytes 4..7  bits 63:32  (big-endian; bits 39:32 in byte 7)

Input handling (MiSTer filter text format):
  * '#' starts a comment; blank lines are ignored.
  * Without a '10bit' line the coefficients are in the 8-bit range (unity
    gain 128, values about -128..128) and are doubled. With '10bit' they are
    already at unity gain 256 (about -256..256) and are used as-is. Either
    way the hardware scale is unity 256.
  * An 'adaptive' line means the file holds two sets (dark, then bright);
    each set is written to its own file with a _dark / _bright suffix.
  * Any phase count per set is accepted (4, 8, 16, 64, 256, ...) and
    resampled to 64 phases by nearest phase: hw phase p uses source row
    floor(p * n / 64). For n < 64 rows are repeated, for n > 64 subsampled.

Usage:
  mister2bin.py [SRC] [DST]

  SRC  filter .txt file or directory (default: Filters_MiSTer/Filters)
  DST  output .bin file (for a file SRC) or directory, mirroring the tree
       (default: filters_bin)
"""
import argparse
import os
import struct
import sys

HW_PHASES = 64
TAPS = 4
BITS = 10
HW_UNITY = 256
HW_MIN, HW_MAX = -(1 << (BITS - 1)), (1 << (BITS - 1)) - 1  # -512..511


class FilterError(Exception):
    pass


def parse(path):
    """Return (sets, scale) where sets is a list of lists of 4-tap rows."""
    rows, ten_bit, adaptive = [], False, False
    with open(path, encoding="utf-8", errors="replace") as f:
        for lineno, line in enumerate(f, 1):
            s = line.split("#", 1)[0].strip()
            if not s:
                continue
            low = s.lower()
            if low == "10bit":
                ten_bit = True
                continue
            if low == "adaptive":
                adaptive = True
                continue
            try:
                vals = [int(v) for v in s.replace(",", " ").split()]
            except ValueError:
                raise FilterError(f"line {lineno}: cannot parse {s!r}")
            if len(vals) != TAPS:
                raise FilterError(
                    f"line {lineno}: expected {TAPS} coefficients, got {len(vals)}")
            rows.append(vals)

    nsets = 2 if adaptive else 1
    if not rows or len(rows) % nsets:
        raise FilterError(f"{len(rows)} coefficient rows cannot be split into "
                          f"{nsets} set(s)")
    n = len(rows) // nsets
    sets = [rows[i * n:(i + 1) * n] for i in range(nsets)]
    scale = 1 if ten_bit else 2
    return sets, scale


def to_words(rows, scale):
    """Resample to HW_PHASES and pack. Returns (words, out_of_unity_count)."""
    n = len(rows)
    words, beyond = [], 0
    for p in range(HW_PHASES):
        vals = [v * scale for v in rows[p * n // HW_PHASES]]
        word = 0
        for v in vals:
            if not HW_MIN <= v <= HW_MAX:
                raise FilterError(f"phase {p}: value {v} does not fit {BITS} bits")
            if abs(v) > HW_UNITY:
                beyond += 1
            word = (word << BITS) | (v & ((1 << BITS) - 1))
        words.append(word)
    return words, beyond


def write_bin(path, words):
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    with open(path, "wb") as f:
        for w in words:
            # Two big-endian 32-bit bus words, low half first (see docstring).
            f.write(struct.pack(">II", w & 0xFFFFFFFF, w >> 32))


def convert(src, dst):
    """Convert one filter file. dst is the .bin path for a single set."""
    sets, scale = parse(src)
    names = [dst] if len(sets) == 1 else [
        dst[:-4] + "_dark.bin", dst[:-4] + "_bright.bin"]
    for rows, out in zip(sets, names):
        words, beyond = to_words(rows, scale)
        write_bin(out, words)
        note = (f", {beyond} value(s) outside -{HW_UNITY}..{HW_UNITY}"
                if beyond else "")
        print(f"{src} -> {out} ({len(rows)} phases, "
              f"{'10bit' if scale == 1 else '8bit x2'}{note})")


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("src", nargs="?", default="Filters_MiSTer/Filters")
    ap.add_argument("dst", nargs="?", default="filters_bin")
    args = ap.parse_args()

    if os.path.isfile(args.src):
        dst = args.dst
        if os.path.isdir(dst) or not dst.endswith(".bin"):
            dst = os.path.join(
                dst, os.path.splitext(os.path.basename(args.src))[0] + ".bin")
        jobs = [(args.src, dst)]
    elif os.path.isdir(args.src):
        jobs = []
        for root, dirs, files in os.walk(args.src):
            dirs.sort()
            for name in sorted(files):
                if not name.lower().endswith(".txt"):
                    continue
                rel = os.path.relpath(os.path.join(root, name), args.src)
                jobs.append((os.path.join(root, name),
                             os.path.join(args.dst,
                                          os.path.splitext(rel)[0] + ".bin")))
    else:
        sys.exit(f"{args.src}: no such file or directory")

    failed = 0
    for src, dst in jobs:
        try:
            convert(src, dst)
        except (FilterError, OSError) as e:
            failed += 1
            print(f"{src}: skipped: {e}", file=sys.stderr)
    print(f"{len(jobs) - failed} of {len(jobs)} filter files converted")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
