#!/usr/bin/env python3
"""NYC Taxi (January 2009 yellow cabs) results: <root>/<machine>/results_10_<E>/**/*_taxi_10_<E>.csv
(dbms,label,iteration,execution_time,response_time). Drops iteration 1; writes <root>/taxi_tables.tex and taxi_cells.csv.
Usage: taxi_tables.py [results/nyc_taxi_per_machine]"""
import csv, glob, os, statistics, sys
ROOT = sys.argv[1] if len(sys.argv) > 1 else 'results/nyc_taxi_per_machine'
SYS = [('postgres', 'PostgreSQL'), ('mysql', 'MySQL'), ('duckdb', 'DuckDB'), ('caracal', 'Caracal SQL'), ('l', 'L')]
if os.environ.get('CARACAL_NATIVE_ONLY') == '1':  # Caracal as built: native C++ plans, no SQL front end
    SYS[3] = ('caracal_native', 'Caracal')
MN = [('mac_container', 'Mac (Linux container, 8 CPUs, 21.5 GB)'), ('mint_laptop', 'Mint laptop (4 cores / 8 threads, 7.5 GB)')]
v = {}
for p in glob.glob(f'{ROOT}/*/results_10_*/**/*_taxi_10_*.csv', recursive=True):
    rel = os.path.relpath(p, ROOT).split(os.sep); m, size = rel[0], rel[1].replace('results_', '')
    for r in csv.DictReader(open(p)):
        if int(r['iteration']) >= 2:
            v.setdefault((m, size, r['dbms'], r['label']), []).append(float(r['response_time']))
def f(x):
    if x < 0.0001: return '$<$0.0001'
    for lim, s in ((100, '%.0f'), (10, '%.1f'), (1, '%.2f'), (0.01, '%.3f')):
        if x >= lim: return s % x
    return '%.4f' % x
cells = []
t = ['\\begin{table}[H]\n\\centering',
     '\\caption{NYC Taxi queries Q1--Q4 on January 2009 yellow-cab trips: response time in seconds, mean (standard deviation) of 10 runs after the first, '
     'per machine and number of trips. Times of PostgreSQL, MySQL, and DuckDB include starting their command-line clients (Section~\\ref{part1}).}',
     '\\label{tab:taxi}\n\\footnotesize\n\\resizebox{\\textwidth}{!}{%\n\\begin{tabular}{l' + 'r' * len(SYS) + '}\n\\toprule',
     'Query & ' + ' & '.join(n for _, n in SYS) + ' \\\\']
for m, mn in MN:
    for size, lab in (('10_5', '$10^5$ trips'), ('10_7', '$10^7$ trips')):
        t.append(f'\\midrule\n\\multicolumn{{{len(SYS) + 1}}}{{l}}{{\\textit{{{mn}, {lab}}}}} \\\\')
        for q in ('Q1', 'Q2', 'Q3', 'Q4'):
            out = []
            for s, _ in SYS:
                x = v.get((m, size, s, q))
                if x:
                    mu, sd = statistics.mean(x), statistics.stdev(x); out.append(f'{f(mu)} ({f(sd)})')
                    cells.append([m, size, s, q, len(x), mu, sd])
                else:
                    out.append('n/a')
            t.append(q + ' & ' + ' & '.join(out) + ' \\\\')
t.append('\\bottomrule\n\\end{tabular}}\n\\end{table}\n')
open(f'{ROOT}/taxi_tables.tex', 'w').write('\n'.join(t))
with open(f'{ROOT}/taxi_cells.csv', 'w', newline='') as fh:
    w = csv.writer(fh); w.writerow(['machine', 'size', 'system', 'query', 'n', 'mean_s', 'sd_s']); w.writerows(cells)
print(len(cells), 'cells')
