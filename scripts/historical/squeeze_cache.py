#!/usr/bin/env python3
"""Evict the page cache without root: touch anonymous memory until little is available, then exit.
The freed memory comes back as large free blocks, so the kernel can then reserve 2 MB huge pages."""
import mmap, time
def avail_mb():
    for l in open('/proc/meminfo'):
        if l.startswith('MemAvailable:'):
            return int(l.split()[1]) // 1024
keep, chunk = [], 128 << 20
while avail_mb() > 400:
    m = mmap.mmap(-1, chunk)
    for i in range(0, chunk, 4096):
        m[i] = 1
    keep.append(m)
print(f'held {len(keep) * 128} MB, {avail_mb()} MB still available')
time.sleep(2)
