#!/usr/bin/env python3
"""Bulk loading results (rerun_tpch_sizes.sh) from the Python logs of scripts/bulk_loading_data.

Reads <root>/<machine>/results_10_<E>/python/python_bulk_loading_data_*.log and writes
<root>/bulk_cells.csv: machine, size, system, method, batch size, n, mean and SD of the response time
(seconds), dropping the first run of each series as in the rest of the paper.
Methods: direct (COPY / LOAD DATA), row (row-by-row INSERT), batch (one COPY / LOAD DATA per batch file
of N rows), executemany (DuckDB: INSERT of N rows per call, from pandas).
Usage: bulk_tables.py [results/tpch_sizes_per_machine]
"""
import csv, glob, os, re, statistics, sys
ROOT = sys.argv[1] if len(sys.argv) > 1 else 'results/tpch_sizes_per_machine'

def series(path):
    """{(method, batch): [response times in run order]}"""
    out, method, batch = {}, None, 0
    sysname = re.search(r'bulk_loading_data_(\w+?)_', os.path.basename(path)).group(1)
    txt = open(path, errors='replace').read()
    txt = re.sub(r'(Inserting rows|Batch \d+)[^\n]*?(?=\n|\d+\.\d+ \d+\.\d+)', '\n', txt)  # tqdm progress
    for line in txt.split('\n'):
        line = line.strip()
        if m := re.match(r'=== Testing with BATCH_SIZE=(\d+)', line): method, batch = 'batch', int(m[1]); continue
        if line.startswith('[COPY]') or line.startswith('[LOAD DATA]'): method, batch = 'direct', 0; continue
        if line.startswith('[INSERT]'): method, batch = 'row', 1; continue
        if line.startswith('Running COPY FROM'): method, batch = 'direct', 0; continue
        if m := re.match(r'Running batch insert \(batch_size=(\d+)\)', line): method, batch = 'executemany', int(m[1]); continue
        if method is None: continue
        if m := re.match(r'Run \d+: Response Time = ([\d.]+)s', line): out.setdefault((method, batch), []).append(float(m[1])); continue
        if m := re.match(r'Response Time: ([\d.]+)s', line): out.setdefault((method, batch), []).append(float(m[1])); continue
        if m := re.match(r'Real Time: ([\d.]+)s', line): out.setdefault((method, batch), []).append(float(m[1])); continue
        if m := re.fullmatch(r'[\d.]+ ([\d.]+)( OK)?', line): out.setdefault((method, batch), []).append(float(m[1])); continue
    return sysname, out

rows = []
for path in sorted(glob.glob(f'{ROOT}/*/results_10_*/python/python_bulk_loading_data_*.log')):
    rel = os.path.relpath(path, ROOT).split(os.sep)
    machine, size = rel[0], rel[1].replace('results_', '')
    big = '_big' in os.path.basename(path) or size == '10_7' and 'duckdb' in path
    if size == '10_7' and '_small' in os.path.basename(path): continue   # the small file, already in the small pass
    sysname, s = series(path)
    for (method, batch), v in s.items():
        w = v[1:] if len(v) > 1 else v
        rows.append([machine, size, os.path.basename(path), {'postgres': 'PostgreSQL', 'mysql': 'MySQL', 'duckdb': 'DuckDB'}[sysname],
                     method, batch, len(w), statistics.mean(w), statistics.stdev(w) if len(w) > 1 else 0.0])
with open(f'{ROOT}/bulk_cells.csv', 'w', newline='') as f:
    wr = csv.writer(f); wr.writerow(['machine', 'size', 'log', 'system', 'method', 'batch', 'n', 'mean_s', 'sd_s']); wr.writerows(rows)
for r in rows: print(r[0][:4], r[1], r[2].replace('python_bulk_loading_data_', '')[:28].ljust(28), r[3].ljust(10), r[4].ljust(11), str(r[5]).rjust(6), r[6], '%.2f (%.2f)' % (r[7], r[8]))

# ---- LaTeX: <root>/bulk_tables.tex ----
# At 10^5 the *_small scripts (the *_big scripts of the small pass load the same file); at 10^7 the *_big scripts.
# The Mac's 10^7 runs are left out: they ran while the Mac's disk filled (Docker's disk image grew with every load),
# and their times rose up to 5-fold during the series.
SKIP = {('mac_container', '10_7')}
def get(machine, size, system, method, batch):
    want = '_small' if size == '10_5' else '_big'
    for r in rows:
        if r[:2] == [machine, size] and r[3] == system and r[4] == method and r[5] == batch and \
           (system == 'DuckDB' or want in r[2]):
            return r[7], r[8]
def fmt(c):
    if not c: return '--'
    m, s = c
    f = lambda x: '%.0f' % x if x >= 100 else '%.1f' % x if x >= 10 else '%.2f' % x if x >= 1 else '%.3f' % x
    return f'{f(m)} ({f(s)})'
MN = {'mac_container': 'Mac (Linux container)', 'mint_laptop': 'Mint laptop'}
SY = ['PostgreSQL', 'MySQL', 'DuckDB']
t = ['\\begin{table}[H]\n\\centering',
     '\\caption{Bulk loading of \\texttt{lineitem}: response time in seconds, mean (standard deviation) of runs 2--10. '
     'Direct path: PostgreSQL \\texttt{COPY}, MySQL \\texttt{LOAD DATA LOCAL INFILE}, DuckDB \\texttt{COPY}. '
     'Batch: one \\texttt{COPY} / \\texttt{LOAD DATA} per file of 100 rows (120{,}515 rows) or 20{,}000 rows (11{,}997{,}996 rows). '
     'Row-by-row: one \\texttt{INSERT} and commit per row; for DuckDB, batches of one row. '
     'As in the first paper, row-by-row insertion was not run with 11{,}997{,}996 rows (about 2 hours per run in PostgreSQL). '
     'The Mac\'s runs with 11{,}997{,}996 rows are not reported: they ran while the Mac\'s disk was filling, and their times rose up to fivefold within a series.}',
     '\\label{tab:p1-bulk}\n\\footnotesize\n\\begin{tabular}{lrrr}\n\\toprule\nSystem & Direct path & Batch & Row-by-row \\\\']
for m in MN:
    for size, bsz, lab in (('10_5', 100, '120{,}515 rows'), ('10_7', 20000, '11{,}997{,}996 rows')):
        if (m, size) in SKIP: continue
        t.append(f'\\midrule\n\\multicolumn{{4}}{{l}}{{\\textit{{{MN[m]}, {lab}}}}} \\\\')
        for s in SY:
            row = get(m, size, s, 'row', 1) if s != 'DuckDB' else get(m, size, s, 'batch', 1)
            t.append(f'{s} & {fmt(get(m, size, s, "direct", 0))} & {fmt(get(m, size, s, "batch", bsz))} & '
                     f'{fmt(row) if size == "10_5" else "not run"} \\\\')
t.append('\\bottomrule\n\\end{tabular}\n\\end{table}\n')
t += ['\\begin{table}[H]\n\\centering',
      '\\caption{Bulk loading of \\texttt{lineitem} by batch size: response time in seconds, mean (standard deviation) of runs 2--10; '
      'one \\texttt{COPY} (PostgreSQL, DuckDB) or \\texttt{LOAD DATA LOCAL INFILE} (MySQL) per batch file. Batch sizes are those of the first paper\'s scripts.}',
      '\\label{tab:p1-batch}\n\\footnotesize\n\\begin{tabular}{rrrr}\n\\toprule\nBatch size (rows) & PostgreSQL & MySQL & DuckDB \\\\']
for m in MN:
    for size, lab, sizes in (('10_5', '120{,}515 rows', [1, 100, 1000, 10000, 50000, 100000]),
                             ('10_7', '11{,}997{,}996 rows', [20000, 40000, 60000, 80000, 100000])):
        if (m, size) in SKIP: continue
        t.append(f'\\midrule\n\\multicolumn{{4}}{{l}}{{\\textit{{{MN[m]}, {lab}}}}} \\\\')
        for b in sizes:
            t.append(f'{b:,}'.replace(',', '{,}') + ' & ' + ' & '.join(fmt(get(m, size, s, 'batch', b)) for s in SY) + ' \\\\')
t.append('\\bottomrule\n\\end{tabular}\n\\end{table}\n')
open(f'{ROOT}/bulk_tables.tex', 'w').write('\n'.join(t))
print('wrote', f'{ROOT}/bulk_tables.tex')
