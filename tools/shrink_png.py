"""Rewrite 8-bit RGB PNGs as 192-colour palette PNGs (standard library only).

    python tools/shrink_png.py <file.png> ...

Used by tools/make_newyear_bg.ps1: the theme pictures must stay under 300 KB.
"""
import struct
import sys
import zlib
from collections import Counter


def read_rgb(path):
    data = open(path, "rb").read()
    pos, idat = 8, b""
    while pos < len(data):
        n = struct.unpack(">I", data[pos:pos + 4])[0]
        kind, body = data[pos + 4:pos + 8], data[pos + 8:pos + 8 + n]
        if kind == b"IHDR":
            w, h, depth, colour = struct.unpack(">IIBB", body[:10])
        elif kind == b"IDAT":
            idat += body
        pos += 12 + n
    if (depth, colour) != (8, 2):
        raise SystemExit(path + ": not an 8-bit RGB png")
    raw, stride, prev, pixels = zlib.decompress(idat), w * 3, bytearray(w * 3), []
    for y in range(h):
        kind = raw[y * (stride + 1)]
        row = bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for i in range(stride):
            a = row[i - 3] if i >= 3 else 0
            b, c = prev[i], prev[i - 3] if i >= 3 else 0
            if kind == 1:
                row[i] = (row[i] + a) & 255
            elif kind == 2:
                row[i] = (row[i] + b) & 255
            elif kind == 3:
                row[i] = (row[i] + (a + b) // 2) & 255
            elif kind == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                row[i] = (row[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        pixels += [tuple(row[i:i + 3]) for i in range(0, stride, 3)]
        prev = row
    return w, h, pixels


def median_cut(counts, colours):
    boxes = [list(counts.items())]
    while len(boxes) < colours:
        spread = lambda box: max((max(c[i] for c, _ in box) - min(c[i] for c, _ in box), i) for i in range(3))
        k = max(range(len(boxes)), key=lambda j: spread(boxes[j])[0] * sum(n for _, n in boxes[j]) ** 0.5)
        box = boxes[k]
        if len(box) < 2:
            break
        axis = spread(box)[1]
        box.sort(key=lambda item: item[0][axis])
        half, seen = sum(n for _, n in box) / 2, 0
        for cut, (_, n) in enumerate(box):
            seen += n
            if seen >= half:
                break
        cut = min(max(cut, 1), len(box) - 1)
        boxes[k:k + 1] = [box[:cut], box[cut:]]
    return [tuple(sum(c[i] * n for c, n in box) // sum(n for _, n in box) for i in range(3)) for box in boxes]


def shrink(path):
    w, h, pixels = read_rgb(path)
    counts = Counter(pixels)
    palette = median_cut(counts, 192)
    near = {c: min(range(len(palette)), key=lambda i: sum((c[k] - palette[i][k]) ** 2 for k in range(3))) for c in counts}
    rows = b"".join(b"\x00" + bytes(near[p] for p in pixels[y * w:(y + 1) * w]) for y in range(h))

    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))

    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 3, 0, 0, 0))
                + chunk(b"PLTE", bytes(v for c in palette for v in c)) + chunk(b"IDAT", zlib.compress(rows, 9))
                + chunk(b"IEND", b""))
    print(path, len(open(path, "rb").read()) // 1024, "KB")


if __name__ == "__main__":
    for name in sys.argv[1:]:
        shrink(name)
