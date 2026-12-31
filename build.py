"""Builds dist/model_boq.rbz (a zip of src). Draws the toolbar icon if missing."""
import struct
import zipfile
import zlib
from pathlib import Path

ROOT = Path(__file__).parent
SRC = ROOT / "src"
ICON = SRC / "model_boq" / "ui" / "icon.png"


def draw_icon(path, n=48):
    teal, white = (11, 100, 112, 255), (255, 255, 255, 255)
    rows = []
    for y in range(n):
        row = b"\0"
        for x in range(n):
            c = teal if 4 <= x < 44 and 4 <= y < 44 else (0, 0, 0, 0)
            if any(t <= y < t + 4 for t in (13, 22, 31)) and (11 <= x < 26 or 30 <= x < 37):
                c = white
            row += bytes(c)
        rows.append(row)

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", n, n, 8, 6, 0, 0, 0))
                     + chunk(b"IDAT", zlib.compress(b"".join(rows))) + chunk(b"IEND", b""))


if not ICON.exists():
    draw_icon(ICON)
out = ROOT / "dist" / "model_boq.rbz"
out.parent.mkdir(exist_ok=True)
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for f in sorted(SRC.rglob("*")):
        if f.is_file():
            z.write(f, f.relative_to(SRC).as_posix())
print(out, out.stat().st_size, "bytes")
