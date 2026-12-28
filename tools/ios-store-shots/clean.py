#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.
"""Turns the raw simulator pictures into the opaque sRGB PNG files of the store (needs ffmpeg).

Usage: clean.py SOURCE DESTINATION

Paints over two marks of the simulator, only where the background around them is plain: the dot
in the top left corner and, on iPad, the window resize handle in the bottom right corner.
Everything else keeps its exact pixels, which is checked after writing.
"""
import glob
import os
import struct
import subprocess
import sys
import zlib


def pixels(path, layout):
    """The decoded picture as raw bytes of `layout` (rgb24 or rgba)."""
    command = ["ffmpeg", "-v", "error", "-i", path, "-f", "rawvideo", "-pix_fmt", layout, "-"]
    return bytearray(subprocess.run(command, stdout=subprocess.PIPE, check=True).stdout)


def fill(data, width, box, color):
    """Paints the box (left, top, right, bottom) with one color."""
    left, top, right, bottom = box
    for y in range(top, bottom):
        data[(y * width + left) * 3:(y * width + right) * 3] = color * (right - left)


def color_at(data, width, x, y):
    """The color of one pixel."""
    start = (y * width + x) * 3
    return bytes(data[start:start + 3])


def clean(source, target):
    """Writes one picture of the store; returns what was painted over."""
    with open(source, "rb") as file:
        width, height = struct.unpack(">II", file.read(24)[16:24])
    data, done = pixels(source, "rgb24"), []
    if set(pixels(source, "rgba")[3::4]) != {255}:
        sys.exit(f"{source}: has transparent pixels")
    if color_at(data, width, 0, 0) != color_at(data, width, 8, 0):
        fill(data, width, (0, 0, 4, 4), color_at(data, width, 8, 0))
        done.append("dot")
    if width == 2064:
        # The handle lies within 64 pixels of the corner. The edge of that square must be plain.
        box = (width - 64, height - 64, width, height)
        plain = color_at(data, width, box[0], box[1])
        edge = [(x, box[1]) for x in range(box[0], width)] + [(box[0], y) for y in range(box[1], height)]
        if any(color_at(data, width, x, y) != plain for x, y in edge):
            sys.exit(f"{source}: the corner of the resize handle is not plain")
        fill(data, width, box, plain)
        done.append("handle")
    command = ["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{width}x{height}",
               "-i", "-", "-pred", "mixed", "-compression_level", "9", target]
    subprocess.run(command, input=bytes(data), check=True)
    with open(target, "rb") as file:
        png = file.read()
    # Keeps the header and the picture only, and says that it is sRGB.
    output, offset = png[:33] + struct.pack(">I", 1) + b"sRGB\0" + struct.pack(">I", zlib.crc32(b"sRGB\0")), 33
    while offset < len(png):
        size = struct.unpack(">I", png[offset:offset + 4])[0] + 12
        if png[offset + 4:offset + 8] in (b"IDAT", b"IEND"):
            output += png[offset:offset + size]
        offset += size
    with open(target, "wb") as file:
        file.write(output)
    if pixels(target, "rgb24") != data:
        sys.exit(f"{target}: the pixels changed")
    return f"{width} x {height}, {len(output)} bytes, painted: {', '.join(done) or 'nothing'}"


os.makedirs(sys.argv[2], exist_ok=True)
for path in sorted(glob.glob(os.path.join(sys.argv[1], "0*.png"))):
    name = os.path.basename(path)
    print(name, clean(path, os.path.join(sys.argv[2], name)))
