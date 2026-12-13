#!/usr/bin/env python3
"""Mean and standard deviation of the per-machine Part I results.

Reads results/part1_per_machine/<machine>/results_10_<E>/**.csv (columns dbms,label,iteration,
execution_time,response_time), drops iteration 1 as the first paper does, and writes one row per
(machine, size, experiment, file, dbms, label) to results/part1_per_machine/summary.csv.
The time is the response time (wall clock) in seconds.
"""
import csv, glob, os, statistics, sys
root = sys.argv[1] if len(sys.argv) > 1 else 'results/part1_per_machine'
out = []
for path in sorted(glob.glob(f'{root}/*/results_10_*/**/*.csv', recursive=True)):
    rel = os.path.relpath(path, root).split(os.sep)
    machine, size = rel[0], rel[1].replace('results_', '')
    if 'work' in rel: continue
    exp = '/'.join(rel[2:-1])
    groups = {}
    try:
        with open(path) as f:
            for r in csv.DictReader(f):
                try: it = int(r['iteration']); t = float(r['response_time'])
                except (KeyError, ValueError, TypeError): continue
                if it < 2: continue
                groups.setdefault((r['dbms'], r['label']), []).append(t)
    except UnicodeDecodeError: continue
    for (dbms, label), v in groups.items():
        out.append([machine, size, exp, rel[-1], dbms, label, len(v),
                    statistics.mean(v), statistics.stdev(v) if len(v) > 1 else 0.0])
with open(f'{root}/summary.csv', 'w', newline='') as f:
    w = csv.writer(f); w.writerow(['machine','size','experiment','file','dbms','label','n','mean_s','sd_s'])
    w.writerows(out)
print(len(out), 'rows')
