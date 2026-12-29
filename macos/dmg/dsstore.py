"""DMG を開いた時の並び（窓の大きさ・背景・アイコンの位置）を .DS_Store に書く。

Finder を操作せずに作るので、GitHub Actions でも動き、Mac の許可もいらない。
使い方：python3 dsstore.py <マウントした場所> <背景画像> <幅> <高さ> <名前=x,y> ...
"""
import ctypes
import os
import plistlib
import struct
import sys
import unicodedata


def alias(path):
    """Finder が背景画像を探すための「エイリアス」を作る。"""
    cs = ctypes.CDLL("/System/Library/Frameworks/CoreServices.framework/CoreServices")
    cs.GetHandleSize.restype = ctypes.c_long
    cs.GetHandleSize.argtypes = [ctypes.c_void_p]
    ref, handle = ctypes.create_string_buffer(80), ctypes.c_void_p()
    for err in (
        cs.FSPathMakeRef(os.fsencode(path), ref, None),
        cs.FSNewAlias(None, ref, ctypes.byref(handle)),
    ):
        if err:
            sys.exit(f"エイリアスを作れませんでした（{err}）")
    data = ctypes.cast(handle, ctypes.POINTER(ctypes.c_void_p))[0]
    return ctypes.string_at(data, cs.GetHandleSize(handle))


def record(name, code, kind, data):
    return name, code, struct.pack(">I", len(name)) + name.encode("utf-16-be") + code + kind + data


def blob(name, code, data):
    return record(name, code, b"blob", struct.pack(">I", len(data)) + data)


def store(records):
    """記録を1枚の表にまとめ、.DS_Store の形（Bud1）にする。"""
    records.sort(key=lambda r: (r[0].lower(), r[1]))
    leaf = struct.pack(">II", 0, len(records)) + b"".join(r[2] for r in records)
    leaf_bits = max(12, (len(leaf) - 1).bit_length())
    leaf_at, info_at = 1 << leaf_bits, 2 << leaf_bits
    head = struct.pack(">5I", 2, 0, len(records), 1, 0x1000)
    used = [(0, 5), (32, 5), (leaf_at, leaf_bits), (info_at, 11)]

    # 使っていない場所を、2のべき乗の大きさごとに書き出す決まりになっている
    free = [[] for _ in range(32)]

    def split(at, bits):
        if (at, bits) in used:
            return
        if not any(at < u + (1 << b) and u < at + (1 << bits) for u, b in used):
            free[bits].append(at)
            return
        split(at, bits - 1)
        split(at + (1 << bits - 1), bits - 1)

    split(0, 31)
    info = struct.pack(">II", 3, 0)
    info += struct.pack(">256I", info_at | 11, 32 | 5, leaf_at | leaf_bits, *[0] * 253)
    info += struct.pack(">IB4sI", 1, 4, b"DSDB", 1)
    info += b"".join(struct.pack(f">I{len(f)}I", len(f), *f) for f in free)

    out = bytearray(4 + info_at + 2048)
    out[0:36] = struct.pack(">I4sIII16x", 1, b"Bud1", info_at, 2048, info_at)
    for at, data in ((32, head), (leaf_at, leaf), (info_at, info)):
        out[4 + at : 4 + at + len(data)] = data
    return bytes(out)


def main():
    root, background, width, height = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
    window = {
        "ShowStatusBar": False, "ShowToolbar": False, "ShowTabView": False,
        "ShowSidebar": False, "ContainerShowSidebar": False, "ShowPathbar": False,
        # 28 はタイトルバーの高さ
        "WindowBounds": "{{200, 200}, {%d, %d}}" % (width, height + 28),
    }
    view = {
        "viewOptionsVersion": 1, "arrangeBy": "none", "iconSize": 112.0, "textSize": 13.0,
        "labelOnBottom": True, "showItemInfo": False, "showIconPreview": True,
        "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0,
        "scrollPositionX": 0.0, "scrollPositionY": 0.0,
        "backgroundType": 2, "backgroundImageAlias": alias(background),
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
    }
    records = [
        blob(".", b"bwsp", plistlib.dumps(window, fmt=plistlib.FMT_BINARY)),
        blob(".", b"icvp", plistlib.dumps(view, fmt=plistlib.FMT_BINARY)),
        record(".", b"vSrn", b"long", struct.pack(">I", 1)),
    ]
    # 濁点の持ち方がディスクごとに違うので、名前はディスクに書かれた通りに使う
    on_disk = {unicodedata.normalize("NFC", n): n for n in os.listdir(root)}
    for item in sys.argv[5:]:
        name, at = item.rsplit("=", 1)
        x, y = map(int, at.split(","))
        name = on_disk[unicodedata.normalize("NFC", name)]
        records.append(blob(name, b"Iloc", struct.pack(">IIII", x, y, 0xFFFFFFFF, 0xFFFF0000)))
    with open(os.path.join(root, ".DS_Store"), "wb") as f:
        f.write(store(records))


main()
