#!/usr/bin/env python3
"""Extract glyph outlines from a TrueType font into lua/ticker/glyphs.lua.

    python3 scripts/glyphs.py JetBrainsMono-Light.ttf > lua/ticker/glyphs.lua

Ticker draws prices as images in Kitty with these shapes. Only the characters a price needs are kept.
The font's licence (SIL OFL 1.1) travels with the data in licenses/JetBrainsMono-OFL.txt.
"""
import struct
import sys

CHARS = "0123456789.,-USD"


def u16(d, p):
    return struct.unpack(">H", d[p:p + 2])[0]


def s16(d, p):
    return struct.unpack(">h", d[p:p + 2])[0]


class Font:
    def __init__(self, path):
        d = self.d = open(path, "rb").read()
        self.t = {}
        for i in range(u16(d, 4)):
            tag, _, off, ln = struct.unpack(">4sIII", d[12 + 16 * i:28 + 16 * i])
            self.t[tag.decode()] = off
        head, hhea, maxp = self.t["head"], self.t["hhea"], self.t["maxp"]
        self.upm = u16(d, head + 18)
        self.ascender, self.descender = s16(d, hhea + 4), s16(d, hhea + 6)
        self.weight = u16(d, self.t["OS/2"] + 4)
        n = u16(d, maxp + 4)
        lo = self.t["loca"]
        if s16(d, head + 50) == 1:
            self.loca = struct.unpack(f">{n + 1}I", d[lo:lo + 4 * (n + 1)])
        else:
            self.loca = [2 * x for x in struct.unpack(f">{n + 1}H", d[lo:lo + 2 * (n + 1)])]
        nh = u16(d, hhea + 34)
        self.adv = [u16(d, self.t["hmtx"] + 4 * i) for i in range(nh)]
        self.cmap = self.read_cmap()

    def read_cmap(self):
        d, off = self.d, self.t["cmap"]
        subs = {}
        for i in range(u16(d, off + 2)):
            pid, eid, so = struct.unpack(">HHI", d[off + 4 + 8 * i:off + 12 + 8 * i])
            subs[(pid, eid)] = off + so
        for key in ((3, 10), (0, 4), (0, 6), (3, 1), (0, 3)):
            s = subs.get(key)
            if s is None:
                continue
            fmt, m = u16(d, s), {}
            if fmt == 12:
                for g in range(struct.unpack(">I", d[s + 12:s + 16])[0]):
                    a, b, gid = struct.unpack(">III", d[s + 16 + 12 * g:s + 28 + 12 * g])
                    for c in range(a, b + 1):
                        m[c] = gid + c - a
                return m
            if fmt == 4:
                seg = u16(d, s + 6) // 2
                ends, starts = s + 14, s + 16 + 2 * seg
                deltas, ranges = starts + 2 * seg, starts + 4 * seg
                for i in range(seg):
                    e, st, dl, ro = u16(d, ends + 2 * i), u16(d, starts + 2 * i), s16(d, deltas + 2 * i), u16(d, ranges + 2 * i)
                    for c in range(st, e + 1):
                        if ro == 0:
                            m[c] = (c + dl) & 0xFFFF
                        else:
                            g = u16(d, ranges + 2 * i + ro + 2 * (c - st))
                            m[c] = (g + dl) & 0xFFFF if g else 0
                return m
        raise SystemExit("no usable cmap")

    def contours(self, g):
        """Contours of glyph g, each a list of (x, y, on_curve)."""
        d = self.d
        start, end = self.t["glyf"] + self.loca[g], self.t["glyf"] + self.loca[g + 1]
        if start == end:
            return []
        nc, p = s16(d, start), start + 10
        if nc < 0:  # composite: shifted copies of other glyphs
            out = []
            while True:
                flags, gi = u16(d, p), u16(d, p + 2)
                p += 4
                if flags & 1:
                    dx, dy = s16(d, p), s16(d, p + 2)
                    p += 4
                else:
                    dx, dy = struct.unpack(">bb", d[p:p + 2])
                    p += 2
                if flags & (8 | 64 | 128) or not flags & 2:
                    raise SystemExit(f"glyph {g}: only shifted components are supported")
                out += [[(x + dx, y + dy, on) for x, y, on in c] for c in self.contours(gi)]
                if not flags & 32:
                    return out
        ends = [u16(d, p + 2 * i) for i in range(nc)]
        p += 2 * nc
        p += 2 + u16(d, p)  # skip the instructions
        npts = ends[-1] + 1 if nc else 0
        flags = []
        while len(flags) < npts:
            f = d[p]
            p += 1
            flags.append(f)
            if f & 8:
                flags += [f] * d[p]
                p += 1
        coords = []
        for short, same in ((2, 16), (4, 32)):
            v, vals = 0, []
            for f in flags:
                if f & short:
                    v += d[p] if f & same else -d[p]
                    p += 1
                elif not f & same:
                    v += s16(d, p)
                    p += 2
                vals.append(v)
            coords.append(vals)
        out, s = [], 0
        for e in ends:
            out.append([(coords[0][i], coords[1][i], bool(flags[i] & 1)) for i in range(s, e + 1)])
            s = e + 1
        return out


def path(contours):
    """TrueType contours as "M x y L x y Q cx cy x y … Z", with the implied on-curve points made explicit."""
    def num(v):
        return ("%g" % v)

    parts = []
    for pts in contours:
        k = next((i for i, q in enumerate(pts) if q[2]), None)
        if k is None:  # all off-curve: start between the first two
            a, b = pts[-1], pts[0]
            pts = [((a[0] + b[0]) / 2, (a[1] + b[1]) / 2, True)] + pts
        else:
            pts = pts[k:] + pts[:k]
        parts.append(f"M {num(pts[0][0])} {num(pts[0][1])}")
        ctrl = None
        for x, y, on in pts[1:] + pts[:1]:
            if on:
                parts.append(f"L {num(x)} {num(y)}" if ctrl is None else f"Q {num(ctrl[0])} {num(ctrl[1])} {num(x)} {num(y)}")
                ctrl = None
            else:
                if ctrl is not None:
                    parts.append(f"Q {num(ctrl[0])} {num(ctrl[1])} {num((ctrl[0] + x) / 2)} {num((ctrl[1] + y) / 2)}")
                ctrl = (x, y)
        parts.append("Z")
    return " ".join(parts)


def main():
    f = Font(sys.argv[1])
    out = [
        "-- Outlines of the characters a price needs, from JetBrains Mono (weight %d), for drawing prices as images." % f.weight,
        "-- Copyright 2020 The JetBrains Mono Project Authors (https://github.com/JetBrains/JetBrainsMono).",
        "-- Licensed under the SIL Open Font License 1.1: see licenses/JetBrainsMono-OFL.txt.",
        "-- Generated by scripts/glyphs.py. Font units, y up; paths are M(ove), L(ine), Q(uadratic) and Z (close).",
        "-- stylua: ignore",
        "return {",
        f"  upm = {f.upm}, ascender = {f.ascender}, descender = {f.descender},",
        "  glyphs = {",
    ]
    for ch in CHARS:
        g = f.cmap[ord(ch)]
        cs = f.contours(g)
        pts = [q for c in cs for q in c]
        box = (min(q[0] for q in pts), min(q[1] for q in pts), max(q[0] for q in pts), max(q[1] for q in pts))
        out.append(
            '    ["%s"] = { adv = %d, box = { %d, %d, %d, %d }, path = "%s" },'
            % (ch, f.adv[min(g, len(f.adv) - 1)], *box, path(cs))
        )
    out += ["  },", "}"]
    print("\n".join(out))


if __name__ == "__main__":
    main()
