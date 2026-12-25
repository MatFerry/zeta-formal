#!/usr/bin/env python3
"""Measure the integer width of prefix envelopes over actual Z64 operands."""
from build_pilot import load, SITES, product, require, magnitude, slices, STEPS


def envelope(x, y, wa, wb, k):
    if not x or not y:
        return 0, 0
    a, b = x >> (wa-k), y >> (wb-k)
    shift = wa+wb-2*k
    return max(1, (a*b) << shift), ((a*b+a+b+1) << shift) - 1


def main():
    rows = load()
    print("Exposure of magnitude prefixes on nonzero operand pairs")
    print("site      width     K   uses   zero_base   span<=lo/256   span<=lo/65536")
    for s in SITES:
        for k in (8, 16, 24, 32, 48, 64):
            if k > min(s.wa, s.wb):
                continue
            n = empty = q8 = q16 = 0
            for age, x, y in rows[s.name]:
                a, b = magnitude(x, s.wa, s.signed[0]), magnitude(y, s.wb, s.signed[1])
                lo, hi = envelope(a, b, s.wa, s.wb, k)
                p = product(s, x, y)
                if 's' in s.signed and p >> (s.wp-1):
                    p = (1 << s.wp) - p
                require(lo <= p <= hi, f"envelope miss {s.name} {age}")
                if a and b:
                    n += 1
                    empty += (a >> (s.wa-k)) * (b >> (s.wb-k)) == 0
                    q8 += (hi-lo)*256 <= lo
                    q16 += (hi-lo)*65536 <= lo
            print(f"{s.name:8} {s.wa:3}x{s.wb:<3} {k:3}  {n:5}   {empty:9}   {q8:12}   {q16:14}")


    print("\nStep-specific windows on nonzero Horner products")
    for k in (16,24,32,48,64,80,96):
        for s in SITES:
            if s.name not in STEPS:
                continue
            data = rows[s.name]
            windows = slices(s, data, k)
            n = empty = q8 = q16 = q20 = exact = 0
            for i, (age, x, y) in enumerate(data):
                da, db = windows[STEPS[s.name]-1-i%STEPS[s.name]]
                a, b = magnitude(x, 120, 's'), magnitude(y, 120, 's')
                lo, hi = envelope(a,b,k+da,k+db,k)
                require(a < 1<<(k+da) and b < 1<<(k+db) and lo <= a*b <= hi, "slice miss")
                if a and b:
                    n += 1
                    empty += (a >> da)*(b >> db) == 0
                    q8 += (hi-lo)*256 <= lo
                    q16 += (hi-lo)*65536 <= lo
                    q20 += (hi-lo)*(1<<20) <= lo
                    neg = (x ^ y) >> 119
                    left, right = (-hi,-lo) if neg else (lo,hi)
                    exact += (left >> 88) == (right >> 88)
            print(f"{s.name:8} 120x120 {k:3}  {n:5}   {empty:9}   {q8:12}   {q16:14}  20-bit {q20:4}  fixed >>>88 {exact:4}")


if __name__ == "__main__":
    main()
