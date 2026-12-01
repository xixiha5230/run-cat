#!/usr/bin/env python3
"""把 .iconset 目录打包成 .icns（不依赖 iconutil）。"""
import struct
import sys
from pathlib import Path

# OSType -> 文件名
CHUNKS = [
    ("icp4", "icon_16x16.png"),
    ("ic11", "icon_16x16@2x.png"),
    ("icp5", "icon_32x32.png"),
    ("ic12", "icon_32x32@2x.png"),
    ("ic07", "icon_128x128.png"),
    ("ic13", "icon_128x128@2x.png"),
    ("ic08", "icon_256x256.png"),
    ("ic14", "icon_256x256@2x.png"),
    ("ic09", "icon_512x512.png"),
    ("ic10", "icon_512x512@2x.png"),
]


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: make_icns.py <Icon.iconset> <out.icns>", file=sys.stderr)
        return 2

    iconset = Path(sys.argv[1])
    output = Path(sys.argv[2])

    body = bytearray()
    for ostype, filename in CHUNKS:
        file = iconset / filename
        data = file.read_bytes()
        body += ostype.encode("ascii")
        body += struct.pack(">I", len(data) + 8)
        body += data

    output.write_bytes(b"icns" + struct.pack(">I", len(body) + 8) + bytes(body))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
