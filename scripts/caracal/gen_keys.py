#!/usr/bin/env python3
"""Generate YCSB transaction key sets exactly like Caracal's ycsb.cc (cloudlab-caracal, b137b6e).

Caracal: ZipfianRandom (foedus/YCSB) over [0, N-1] with theta, key = next() % N;
with g_contention_key = 0 (default), keys whose low nr_lsb bits are all zero are rejected,
nr_lsb = floor(log2 N) - 6; the 10 keys of one transaction are distinct.
Output: one line per transaction, "id<TAB>{k1,...,k10}", for COPY into PostgreSQL.
Usage: gen_keys.py N THETA COUNT SEED
"""
import math, random, sys

def main():
    n, theta, count, seed = int(sys.argv[1]), float(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
    rnd = random.Random(seed)
    mx = n - 1
    zeta = lambda m: sum(1.0 / (i + 1) ** theta for i in range(m))
    zetan = zeta(n)
    alpha = 1.0 / (1.0 - theta)
    eta = (1 - (2.0 / n) ** (1 - theta)) / (1 - zeta(2) / zetan)
    half = 1.0 + 0.5 ** theta

    def nxt():
        u = rnd.randint(0, mx) / mx
        uz = u * zetan
        if uz < 1.0:
            return 0
        if uz < half:
            return 1
        return int(mx * (eta * u - eta + 1) ** alpha)

    nr_lsb = (n.bit_length() - 1) - 6
    mask = (1 << nr_lsb) - 1 if nr_lsb > 0 else 0
    out = sys.stdout
    for t in range(1, count + 1):
        keys = []
        while len(keys) < 10:
            k = nxt() % n
            if (k & mask) == 0 or k in keys:
                continue
            keys.append(k)
        out.write("%d\t{%s}\n" % (t, ",".join(map(str, keys))))

if __name__ == "__main__":
    main()
