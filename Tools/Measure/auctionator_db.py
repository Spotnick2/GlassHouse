"""Decode Auctionator's saved price database (CBOR chunks) for Glass House's sizing.

Usage (the chunks come from extract_auctionator.lua):
    python -I auctionator_db.py stats  <chunk-prefix>
    python -I auctionator_db.py export <chunk-prefix> <out.tsv>

<chunk-prefix> is what extract_auctionator.lua was given: the files are
<prefix>_<Partition>_<n>.cbor. `export` writes one line per key for
membench.lua: key \t lastMin \t day:min:qty,day:min:qty,...

Auctionator (Forever) keeps AUCTIONATOR_PRICE_DATABASE[partition] as CBOR
strings of 10 000 keys each. A key is an itemID ("2589") or a suffix key
("gr:<itemID>:<suffix>"); an entry is {m = last min, h = {day = high min},
l = {day = low min}, a = {day = quantity}}, day = days since 2020-01-01.
Only the format is read here; none of Auctionator's code is used.
"""
import collections
import glob
import statistics
import struct
import sys


def dec(b, i):
    """A minimal CBOR decoder: what Auctionator's chunks use."""
    ib = b[i]
    mt, ai = ib >> 5, ib & 31
    i += 1
    if ai < 24:
        val = ai
    elif ai in (24, 25, 26, 27):
        n = {24: 1, 25: 2, 26: 4, 27: 8}[ai]
        val = int.from_bytes(b[i:i + n], 'big')
        i += n
    elif ai == 31:
        val = None
    else:
        raise ValueError(f'additional info {ai} at {i}')
    if mt == 0:
        return val, i
    if mt == 1:
        return -1 - val, i
    if mt in (2, 3):
        s = b[i:i + val]
        return s.decode('utf-8', 'replace'), i + val
    if mt == 4:
        out = []
        for _ in range(val):
            x, i = dec(b, i)
            out.append(x)
        return out, i
    if mt == 5:
        out = {}
        if val is None:
            while b[i] != 0xff:
                k, i = dec(b, i)
                out[k], i = dec(b, i)
            return out, i + 1
        for _ in range(val):
            k, i = dec(b, i)
            out[k], i = dec(b, i)
        return out, i
    if mt == 6:
        return dec(b, i)
    if mt == 7:
        if ai == 20:
            return False, i
        if ai == 21:
            return True, i
        if ai == 22:
            return None, i
        if ai == 27:
            return struct.unpack('>d', b[i - 8:i])[0], i
        return val, i
    raise ValueError(f'major type {mt}')


def load(prefix):
    """{partition: {key: entry}} from <prefix>_<Partition>_<n>.cbor."""
    parts = collections.defaultdict(dict)
    for fn in sorted(glob.glob(prefix + '_*_*.cbor')):
        partition = fn[len(prefix) + 1:].rsplit('_', 1)[0]
        with open(fn, 'rb') as f:
            m, _ = dec(f.read(), 0)
        parts[partition].update({k: e for k, e in m.items() if isinstance(e, dict)})
    return parts


def stats(prefix):
    for partition, items in load(prefix).items():
        suffix = sum(1 for k in items if str(k).startswith('gr:'))
        days = [len(e.get('h') or {}) for e in items.values()]
        per_day = collections.Counter(d for e in items.values() for d in (e.get('h') or {}))
        print(f'{partition}: keys={len(items)} plain={len(items) - suffix} suffix={suffix} '
              f'history days mean={statistics.mean(days):.2f} max={max(days)}')
        print('  keys seen per day (newest 12):', sorted(per_day.items())[-12:])


def export(prefix, out):
    n = 0
    with open(out, 'w', encoding='utf-8', newline='\n') as o:
        for items in load(prefix).values():
            for k, e in items.items():
                h, a = e.get('h') or {}, e.get('a') or {}
                hist = ','.join(f'{d}:{h[d]}:{a.get(d, 0)}' for d in sorted(h))
                o.write(f'{k}\t{e.get("m", 0)}\t{hist}\n')
                n += 1
    print('exported', n, 'keys to', out)


if __name__ == '__main__':
    if len(sys.argv) >= 3 and sys.argv[1] == 'stats':
        stats(sys.argv[2])
    elif len(sys.argv) >= 4 and sys.argv[1] == 'export':
        export(sys.argv[2], sys.argv[3])
    else:
        sys.exit(__doc__)
