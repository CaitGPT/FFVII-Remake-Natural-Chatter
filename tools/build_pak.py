"""Build NaturalChatter_P.pak: the wait before a passer-by repeats a line, times --scale (default 10).

Usage: python tools/build_pak.py <EventPriorityDistance without extension> <out.pak> [--scale 10]

The input is your own copy of the game's DataObject/Resident/EventPriorityDistance (.uasset and .uexp); no game file is
in this repository. Every row that lets a line repeat gets TimeBeforeRepeat and RepeatRandomBias times the scale. Both
are 4-byte numbers, so the table keeps its size and layout. TestPriorityData is left alone.
"""
import argparse
import hashlib
import struct

GAME_PATH = "End/Content/GameContents/DataObject/Resident/EventPriorityDistance"
PROPS = ["RepeatDist", "TimeBeforeRepeat", "RepeatRandomBias", "MinPriority", "InnerDist", "OuterDist"]
TYPES = [9, 7, 7, 7, 9, 9]                      # 7 = int32, 9 = float
ROW = 8 + 4 * len(PROPS)
LIMIT = 2**31 // 4


def names(uasset):
    """The name map of a UE 4.18 package header."""
    p = 24 + 20 * struct.unpack_from("<i", uasset, 20)[0] + 4
    n, = struct.unpack_from("<i", uasset, p)
    p += 4 + (n if n >= 0 else -2 * n) + 4
    count, at = struct.unpack_from("<ii", uasset, p)
    out = []
    for _ in range(count):
        n, = struct.unpack_from("<i", uasset, at)
        at += 4
        size = n if n >= 0 else -2 * n
        out.append(uasset[at:at + size].decode("latin1" if n >= 0 else "utf-16-le").rstrip("\0"))
        at += size + 4
    return out


def rows(uasset, uexp):
    """[(row name, offset of its values)], after checking that this is the table we know."""
    table = names(uasset)
    count, props = struct.unpack_from("<ii", uexp, 10)
    found = [(table[struct.unpack_from("<i", uexp, 18 + 9 * i)[0]], uexp[18 + 9 * i + 8]) for i in range(props)]
    start = 18 + 9 * props
    if found != list(zip(PROPS, TYPES)) or start + ROW * count + 4 != len(uexp):
        raise SystemExit("not the EventPriorityDistance table this was written for: " + repr(found))
    out = []
    for i in range(count):
        at = start + ROW * i
        index, number = struct.unpack_from("<ii", uexp, at)
        out.append((table[index] + ("_%d" % (number - 1) if number else ""), at + 8))
    return out


def scale_table(uasset, uexp, scale):
    data, changed = bytearray(uexp), []
    for name, at in rows(uasset, uexp):
        wait, bias = struct.unpack_from("<ii", data, at + 4)
        if name == "TestPriorityData" or wait <= 0:
            continue
        new = min(round(wait * scale), LIMIT), min(round(bias * scale), LIMIT)
        struct.pack_into("<ii", data, at + 4, *new)
        changed.append((name, wait, new[0]))
    return bytes(data), changed


def pak(files, mount="../../../"):
    """A version 4 .pak as the game's own (UE 4.18), neither compressed nor encrypted. files: {path: bytes}."""
    def text(s):
        b = s.encode() + b"\0"
        return struct.pack("<i", len(b)) + b

    def entry(offset, data):
        return struct.pack("<qqqi", offset, len(data), len(data), 0) + hashlib.sha1(data).digest() + struct.pack("<BI", 0, 0)
    body, index = b"", text(mount) + struct.pack("<i", len(files))
    for path, data in files.items():
        offset = len(body)
        body += entry(0, data) + data
        index += text(path) + entry(offset, data)
    footer = struct.pack("<BIIqq", 0, 0x5A6F12E1, 4, len(body), len(index)) + hashlib.sha1(index).digest()
    return body + index + footer


def main():
    p = argparse.ArgumentParser()
    p.add_argument("table")
    p.add_argument("out")
    p.add_argument("--scale", type=float, default=10)
    a = p.parse_args()
    with open(a.table + ".uasset", "rb") as f:
        uasset = f.read()
    with open(a.table + ".uexp", "rb") as f:
        uexp = f.read()
    new, changed = scale_table(uasset, uexp, a.scale)
    out = pak({GAME_PATH + ".uasset": uasset, GAME_PATH + ".uexp": new})
    with open(a.out, "wb") as f:
        f.write(out)
    print("%s: %d rows, %d bytes, sha256 %s" % (a.out, len(changed), len(out), hashlib.sha256(out).hexdigest()))
    for name, was, now in changed:
        print("  %-60s %6.1f s -> %6.1f s" % (name, was / 1000, now / 1000))


if __name__ == "__main__":
    main()
