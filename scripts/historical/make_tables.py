#!/usr/bin/env python3
"""LaTeX tables for the lecture-notes experiments with only historical results (scripts/historical).

Reads results/historical/<machine>/results_10_<E>/ (hist.py CSVs for PostgreSQL, MySQL, DuckDB;
caracal/caracal_h*.csv; l/l_h*.csv) and writes results/historical/historical_tables.tex.
Query experiments: mean (SD) response time in seconds of the runs after the first.
Concurrent experiments: mean (SD) over the runs (3 per setting) of throughput or of the reported counts.
Usage: make_tables.py [results/historical]
"""
import csv, glob, math, os, re, statistics, sys

ROOT = sys.argv[1] if len(sys.argv) > 1 else 'results/historical'
MACHINES = [('mac_container', 'Mac (Linux container, 8 CPUs, 21.5 GB)'),
            ('mint_laptop', 'Mint laptop (4 cores / 8 threads, 7.5 GB)')]
SIZES = {'10_5': '$10^5$', '10_7': '$10^7$'}
SYS5 = [('postgres', 'PostgreSQL'), ('mysql', 'MySQL'), ('duckdb', 'DuckDB'), ('caracal_native', 'Caracal'), ('l', 'L')]
SYS3 = SYS5[:3]
# cells that could not run: (machine, size, system, experiment) -> mark
MISSING = {('mint_laptop', '10_7', 'caracal_native', 'approx'): 'mem'}  # TPC-H with the samples did not fit in Caracal's 3 GB


def fmt(x):
    if x is None or (isinstance(x, float) and math.isnan(x)):
        return '--'
    if x == 0:
        return '0'
    if abs(x) >= 100:
        return f'{x:.0f}'
    if abs(x) < 0.0001:
        return '$<$0.0001'
    d = max(0, 2 - int(math.floor(math.log10(abs(x)))))
    return f'{x:.{d}f}'


def cell(v, sd=True):
    if not v:
        return None
    m = statistics.mean(v)
    s = statistics.stdev(v) if len(v) > 1 else 0.0
    return f'{fmt(m)} ({fmt(s)})' if sd else fmt(m)


def read_times(path, dbms=None, drop_first=True):
    """{label: [times]} from a dbms,label,iteration,execution_time,response_time file"""
    out = {}
    if not os.path.exists(path):
        return out
    with open(path, newline='') as f:
        r = csv.reader(f)
        next(r, None)
        for row in r:
            if len(row) < 5:
                continue
            d, label, it, rt = row[0], ','.join(row[1:-3]), int(row[-3]), row[-1]
            if dbms and d != dbms:
                continue
            if drop_first and it == 1:
                continue
            try:
                out.setdefault((d, label), []).append(float(rt))
            except ValueError:
                pass
    return out


def read_metrics(path):
    """{(dbms, label, metric): [values]}"""
    out = {}
    if not os.path.exists(path):
        return out
    with open(path, newline='') as f:
        for r in csv.DictReader(f):
            try:
                out.setdefault((r['dbms'], r['label'], r['metric']), []).append(float(r['value']))
            except ValueError:
                pass
    return out


def merged(reader, m, e, fname, **kw):
    """a file of results_<e>, with the systems rerun in results_<e>_fix* (fixed hist.py) replacing theirs"""
    main = reader(os.path.join(ROOT, m, f'results_{e}', fname), **kw)
    for d in sorted(glob.glob(os.path.join(ROOT, m, f'results_{e}_fix*'))):  # _fix, then _fixmy
        fix = reader(os.path.join(d, fname), **kw)
        redo = {k[0] for k in fix}
        main = {k: v for k, v in main.items() if k[0] not in redo}
        main.update(fix)
    return main


def times_for(m, e, exp):
    """{(dbms, label): [times]} from the SQL, Caracal and L files of one machine and size"""
    base = os.path.join(ROOT, m, f'results_{e}')
    t = merged(read_times, m, e, f'{exp}_{e}.csv')
    for f in glob.glob(os.path.join(base, 'caracal', f'caracal_h{exp}_{e}.csv')):
        t.update({k: v for k, v in read_times(f).items() if k[0] == 'caracal_native'})
    for f in glob.glob(os.path.join(base, 'l', f'l_h{exp}_{e}.csv')):
        t.update(read_times(f))
    if exp == 'superlin':  # L's splits saved to files, a separate run
        t.update({k: v for k, v in read_times(os.path.join(base, 'l', f'l_hsuperlindisk_{e}.csv')).items() if not k[1].endswith('in memory')})
    return t


def table(label, title, note, header, body, ncols):
    out = ['\\begin{table}[H]', '\\centering',
           f'\\caption{{{title}. {note} ``--\'\': does not apply or did not run; ``mem\'\': did not fit in memory.}}', f'\\label{{tab:hist-{label}}}',
           '\\footnotesize', '\\resizebox{\\textwidth}{!}{%', '\\begin{tabular}{l' + 'r' * (ncols - 1) + '}', '\\toprule',
           ' & '.join(header) + ' \\\\', '\\midrule']
    out += body
    out += ['\\bottomrule', '\\end{tabular}}', '\\end{table}', '']
    return '\n'.join(out)


def query_table(exp, title, note, rows, systems=SYS5):
    """rows: [(row label, {dbms: label in that system's files})]"""
    body = []
    for m, mname in MACHINES:
        for e, ename in SIZES.items():
            t = times_for(m, e, exp)
            if not t:
                continue
            body.append(f'\\multicolumn{{{len(systems) + 1}}}{{l}}{{\\textit{{{mname}, {ename} rows}}}} \\\\')
            for rl, sel in rows:
                cells = []
                for s, _ in systems:
                    lab = sel.get(s)
                    v = t.get((s, lab)) if lab else None
                    mark = MISSING.get((m, e, s, exp))
                    cells.append(mark if (mark and not v) else (cell(v) or '--'))
                if any(c != '--' for c in cells):  # a setting that no system ran on this machine has no row
                    body.append(f'{rl} & ' + ' & '.join(cells) + ' \\\\')
            body.append('\\midrule')
    if body and body[-1] == '\\midrule':
        body.pop()
    return table(exp, title, note, ['Setting'] + [n for _, n in systems], body, len(systems) + 1)


def same(label, systems=('postgres', 'mysql', 'duckdb', 'caracal_native', 'l')):
    return {s: label for s in systems}


def conc_table(exp, title, note, metric, rows_of, systems=SYS3, scale=1.0, sd=True):
    """one row per label of the 10^5 run (the concurrent experiments run once per machine)"""
    body = []
    for m, mname in MACHINES:
        base = os.path.join(ROOT, m, 'results_10_5')
        mt = merged(read_metrics, m, '10_5', f'{exp}_10_5_metrics.csv')
        if not mt:
            continue
        body.append(f'\\multicolumn{{{len(systems) + 1}}}{{l}}{{\\textit{{{mname}}}}} \\\\')
        for rl, sel in rows_of:
            cells = []
            for s, _ in systems:
                v = mt.get((s, sel.get(s), metric)) if sel.get(s) else None
                cells.append(cell([x * scale for x in v], sd) if v else '--')
            body.append(f'{rl} & ' + ' & '.join(cells) + ' \\\\')
        body.append('\\midrule')
    if body and body[-1] == '\\midrule':
        body.pop()
    return table(exp, title, note, ['Setting'] + [n for _, n in systems], body, len(systems) + 1)


THREADS = [1, 2, 4, 8]
out = []
out.append(query_table('views', 'Views on a join: time for 100 point queries, in seconds, mean (standard deviation) of 10 runs after the first',
    'The view \\texttt{techlocation} joins \\texttt{employee} (primary key \\texttt{ssnum}) with \\texttt{techdept} (100 of the 1000 departments); '
    'the rewritten query reads \\texttt{employee} alone. Caracal\'s plans look up \\texttt{employee}, then \\texttt{techdept}, in their primary indexes. '
    'L runs the q view (\\texttt{::}, computed once and kept until a table changes) and the join written in the query.',
    [('Selection on the view (join)', same('View (join)')),
     ('Join written in the query (L)', {'l': 'Join written in the query'}),
     ('Selection on the base table', same('Base table'))]))
out.append(query_table('superlin', 'Circumventing superlinearity: splitting the sales into successful and unsuccessful sales, in seconds, mean (standard deviation) of 10 runs after the first',
    'Sales: $10^5$ rows in the $10^5$ run and $10^6$ rows in the $10^7$ run; 400 customers, 40 items, and 1 store per 1000 sales, as in the slides; '
    'each reference misses its table with probability 3\\%. L has no transactions or indexes on these tables: its two forms are membership tests '
    '(\\texttt{in}) and left joins (\\texttt{lj}), in memory, or with both result tables also saved to files, without and with forcing the files to disk (Mac only). The plans we wrote for Caracal only read, so it was not run.',
    [('Insert, then delete', same('Insert, then delete', ('postgres', 'mysql', 'duckdb'))),
     ('Small batches', same('Small batches', ('postgres', 'mysql', 'duckdb'))),
     ('Outer join', {'postgres': 'Outer join', 'mysql': 'Outer join', 'duckdb': 'Outer join', 'l': 'Outer join (lj)'}),
     ('Outer join, saved to files (L)', {'l': 'Outer join (lj) written to files'}),
     ('Outer join, forced to disk (L)', {'l': 'Outer join (lj) forced to disk'}),
     ('Membership tests (L, \\texttt{in})', {'l': 'Membership tests (in)'}),
     ('Membership tests, saved to files (L)', {'l': 'Membership tests (in) written to files'}),
     ('Membership tests, forced to disk (L)', {'l': 'Membership tests (in) forced to disk'})]))
out.append(query_table('matview', 'Materialized views: vendor totals, in seconds, mean (standard deviation) of 10 runs after the first',
    'Orders: $10^5$ rows in the $10^5$ run and $10^6$ rows in the $10^7$ run. PostgreSQL has materialized views (rebuilt by \\texttt{REFRESH}); MySQL, '
    'DuckDB, Caracal, and L keep the totals in a table rebuilt from the query. Incremental maintenance: a trigger in PostgreSQL and MySQL '
    '(DuckDB has no triggers), a function that inserts and updates the totals in L. The plans we wrote for Caracal only read.',
    [('Query on the join', same('Query on the join')),
     ('Query on the materialized view', same('Query on the materialized view')),
     ('Rebuild the materialized view', same('Rebuild the materialized view', ('postgres', 'mysql', 'duckdb', 'l'))),
     ('1000 inserts, no maintenance', {'postgres': '1000 inserts, no maintenance', 'mysql': '1000 inserts, no maintenance',
                                       'duckdb': '1000 inserts, no maintenance', 'l': '1000 inserts without maintenance'}),
     ('1000 inserts, incremental maintenance', {'postgres': '1000 inserts, incremental maintenance (trigger)',
                                                'mysql': '1000 inserts, incremental maintenance (trigger)',
                                                'l': '1000 inserts with incremental maintenance'})]))
arows = []
for qn in ('Q1', '6-way join'):
    for pct in ('full data', '10', '1'):
        sql = f'{qn}, {pct}% sample' if pct != 'full data' else f'{qn}, full data'
        ol = f'{qn} {pct}pct sample' if pct != 'full data' else f'{qn} full data'
        rl = f'{qn}, {pct}\\% sample' if pct != 'full data' else f'{qn}, full data'
        arows.append((rl, {'postgres': sql, 'mysql': sql, 'duckdb': sql, 'caracal_native': ol, 'l': ol}))
out.append(query_table('approx', 'Approximation by sampling: TPC-H Q1 and a 6-way join, in seconds, mean (standard deviation) of 10 runs after the first',
    'TPC-H at the paper\'s two \\texttt{lineitem} sizes; the samples keep the \\texttt{lineitem} and \\texttt{orders} rows whose order key is a multiple '
    'of 100 (1\\%) or 10 (10\\%), and the customers of those orders.', arows))
# sampling errors (the same in every system: the samples are deterministic)
body = []
for m, mname in MACHINES:
    for e, ename in SIZES.items():
        mt = merged(read_metrics, m, e, f'approx_{e}_metrics.csv')
        if not mt:
            continue
        cells = []
        for qn in ('Q1', '6-way join'):
            for pct in ('10', '1'):
                lab = f'{qn}, {pct}% sample'
                err = mt.get(('postgres', lab, 'max relative error'))
                miss = mt.get(('postgres', lab, 'groups missing'))
                c = f'{100 * err[-1]:.1f}\\%' if err and not math.isnan(err[-1]) else '--'
                if miss and miss[-1]:
                    c += f' ({int(miss[-1])} groups missing)'
                cells.append(c)
        body.append(f'{mname}, {ename} rows & ' + ' & '.join(cells) + ' \\\\')
out.append(table('approx-error', 'Approximation by sampling: largest relative error of any value of the result',
    'Sums and counts on a sample are scaled by 100 or 10; averages are not. The errors are those of every system (the samples are the same rows).',
    ['Run', 'Q1, 10\\%', 'Q1, 1\\%', '6-way, 10\\%', '6-way, 1\\%'], body, 5))
out.append(conc_table('counter', 'Counters: throughput of 10{,}000 insert transactions, in transactions per second, mean (standard deviation) of 3 runs',
    'The key comes from the system (a sequence; MySQL \\texttt{AUTO\\_INCREMENT}) or from a counter table read and incremented in each inserting '
    'transaction (\\texttt{SELECT ... FOR UPDATE} in PostgreSQL and MySQL; DuckDB retries the transactions that conflict). Caracal and L do not apply (see the text).',
    'throughput (tx/s)', [(f'{mode}, {n} thread{"s" if n > 1 else ""}', same(f'{mode}, {n} threads', ('postgres', 'mysql', 'duckdb')))
                          for mode in ('System counter', 'Ad hoc counter table') for n in THREADS]))
out.append(conc_table('locking', 'Locking overhead: throughput of 10{,}000 single-row transactions by one client, in transactions per second, mean (standard deviation) of 3 runs',
    'Row locking is each system\'s default; table locking locks the table in each transaction (PostgreSQL \\texttt{LOCK TABLE ... IN EXCLUSIVE MODE}, '
    'MySQL \\texttt{LOCK TABLES ... WRITE}). DuckDB has no locks (optimistic concurrency).',
    'throughput (tx/s)', [(f'{op}, {lk}', same(f'{op}, {lk}', ('postgres', 'mysql'))) for lk in ('row locking', 'table locking') for op in ('Update', 'Insert')],
    systems=SYS3[:2]))
out.append(conc_table('insertpts', 'Insertion points: throughput of 10{,}000 insert transactions, in transactions per second, mean (standard deviation) of 3 runs',
    'Primary key on \\texttt{ssnum} (MySQL: clustered; PostgreSQL: a B-tree beside the heap; DuckDB: an ART index), or on (\\texttt{att}, \\texttt{ssnum}) '
    'with \\texttt{att} a hash of the key (1021 values).',
    'throughput (tx/s)', [(f'{mode}, {n} thread{"s" if n > 1 else ""}', same(f'{mode}, {n} threads', ('postgres', 'mysql', 'duckdb')))
                          for mode in ('Sequential key', 'Random key', 'Hashed key (1021 values)') for n in THREADS]))
# isolation: correct sums and swap throughput
for metric, what in (('correct', 'Share of the summation queries that returned the correct total, in percent'),
                     ('swaps/s', 'Swap transactions per second'),
                     ('drift', 'Lost updates: runs (of 3) after which the total balance had changed, and the largest change')):
    body = []
    for m, mname in MACHINES:
        mt = merged(read_metrics, m, '10_5', 'isolation_10_5_metrics.csv')
        if not mt:
            continue
        body.append(f'\\multicolumn{{4}}{{l}}{{\\textit{{{mname}}}}} \\\\')
        for lev, duck in (('Read Committed', None), ('Repeatable Read', 'Snapshot'), ('Serializable', None)):
            for n in THREADS:
                cells = []
                for s in ('postgres', 'mysql', 'duckdb'):
                    l = f'{(duck if s == "duckdb" else lev) if (s != "duckdb" or duck) else ""}, {n} swap threads'
                    if s == 'duckdb' and not duck:
                        cells.append('--'); continue
                    if metric == 'correct':
                        g, b = mt.get((s, l, 'correct sums')), mt.get((s, l, 'wrong sums'))
                        cells.append(f'{100 * sum(g) / (sum(g) + sum(b)):.1f}' if g and (sum(g) + sum(b)) else '--')
                    elif metric == 'drift':
                        v = mt.get((s, l, 'total drift'))
                        cells.append(f'{sum(1 for x in v if x)} ({fmt(max(abs(x) for x in v))})' if v else '--')
                    else:
                        v = mt.get((s, l, 'swaps/s'))
                        cells.append(cell(v) if v else '--')
                rl = f'{lev}{" (DuckDB: snapshot)" if duck else ""}, {n} thread{"s" if n > 1 else ""}'
                body.append(f'{rl} & ' + ' & '.join(cells) + ' \\\\')
        body.append('\\midrule')
    if body and body[-1] == '\\midrule':
        body.pop()
    out.append(table('isolation-' + {'correct': 'correct', 'drift': 'lost'}.get(metric, 'tput'), f'Isolation levels: {what}',
        'One thread sums all balances while $N$ threads swap the balances of two accounts, for 10 seconds; 3 runs per setting. '
        'DuckDB offers only snapshot isolation. Caracal and L do not apply (see the text).',
        ['Setting', 'PostgreSQL', 'MySQL', 'DuckDB'], body, 4))

# ------------------------------------------------------------------ storage experiments (storage.py; laptop only)
SB = os.path.join(ROOT, 'mint_laptop', 'storage_10_7')
SNAME = 'Mint laptop (4 cores / 8 threads, 7.5 GB, NVMe SSD)'


def smetric(exp):
    return read_metrics(os.path.join(SB, f'{exp}_10_7_metrics.csv'))


def stimes(exp):
    return read_times(os.path.join(SB, f'{exp}_10_7.csv'), drop_first=False)


if os.path.isdir(SB):
    mt = smetric('groupcommit')
    gen = [('No delay (default)', {'postgres': 'commit_delay 0', 'mysql': 'group commit delay 0', 'duckdb': 'default'}),
           ('Delay of 100 $\\mu$s', {'postgres': 'commit_delay 100 us', 'mysql': 'group commit delay 100 us'}),
           ('Delay of 1000 $\\mu$s', {'postgres': 'commit_delay 1000 us', 'mysql': 'group commit delay 1000 us'}),
           ('No wait for the log', {'postgres': 'synchronous_commit off', 'mysql': 'flush log at commit off (2)'})]
    body = []
    for rl, sel in gen:
        for nt in (1, 4, 16):
            th = f'{nt} thread{"s" if nt > 1 else ""}'
            cells = []
            for sy, _ in SYS3:
                v = mt.get((sy, f'{sel[sy]}, {th}', 'throughput (tx/s)')) if sy in sel else None
                cells.append(cell(v) if v else '--')
            body.append(f'{rl}, {th} & ' + ' & '.join(cells) + ' \\\\')
    out.append(table('groupcommit', 'Group commit: throughput of 20{,}000 single-row insert transactions, in transactions per second, mean (standard deviation) of 3 runs',
        f'{SNAME}. Delay: PostgreSQL \\texttt{{commit\\_delay}} (with \\texttt{{commit\\_siblings}} 1), MySQL \\texttt{{binlog\\_group\\_commit\\_sync\\_delay}}. '
        'No wait for the log: PostgreSQL \\texttt{synchronous\\_commit = off}; MySQL \\texttt{innodb\\_flush\\_log\\_at\\_trx\\_commit = 2} and \\texttt{sync\\_binlog = 0}. '
        'DuckDB has no group-commit setting.', ['Setting'] + [n for _, n in SYS3], body, 4))

    mt = smetric('checkpoint')
    sel = {'Frequent checkpoints': {'postgres': 'frequent checkpoints (max_wal_size 32MB, timeout 30s)', 'mysql': 'small redo log (8MB)', 'duckdb': 'checkpoint threshold 1MB'},
           'Rare checkpoints': {'postgres': 'rare checkpoints (max_wal_size 8GB, timeout 1h)', 'mysql': 'large redo log (1GB)', 'duckdb': 'checkpoint threshold 1GB'}}
    body = []
    for rl, m in sel.items():
        body.append(f'{rl} & ' + ' & '.join(cell(mt.get((sy, m[sy], 'throughput (tx/s)'))) or '--' for sy, _ in SYS3) + ' \\\\')
    for rl, m in sel.items():
        v = mt.get(('postgres', m['postgres'], 'checkpoints'))
        body.append(f'PostgreSQL checkpoints per run, {rl.lower()} & {cell(v, sd=False) if v else "--"} & & \\\\')
    out.append(table('checkpoint', 'Checkpoints: throughput of single-row updates by 4 threads on $10^6$ accounts, in transactions per second, mean (standard deviation) of 3 runs of 30 seconds',
        f'{SNAME}. Frequent: PostgreSQL \\texttt{{max\\_wal\\_size}} 32 MB and \\texttt{{checkpoint\\_timeout}} 30 s; MySQL \\texttt{{innodb\\_redo\\_log\\_capacity}} 8 MB; '
        'DuckDB \\texttt{checkpoint\\_threshold} 1 MB. Rare: 8 GB and 1 hour; 1 GB; 1 GB.', ['Setting'] + [n for _, n in SYS3], body, 4))

    mt = smetric('bufsize')
    sizes = sorted({k[1].split('buffer ')[1] for k in mt if 'buffer ' in k[1]}, key=lambda x: float(x[:-2]) * (1024 if x.endswith('GB') else 1))
    body = []
    for qn in ('Scan query', 'Multipoint query'):
        for sz in sizes:
            body.append(f'{qn}, buffer {sz} & ' + ' & '.join(cell(mt.get((sy, f'{qn}, buffer {sz}', 'queries/s'))) or '--' for sy, _ in SYS3) + ' \\\\')
    tsz = ' and '.join(f'{n} {int(mt[(sy, "table size", "MB")][0])} MB' for sy, n in SYS3[:2] if (sy, 'table size', 'MB') in mt)
    out.append(table('bufsize', 'Buffer size: throughput of scan and multipoint queries on a warm buffer, in queries per second, mean (standard deviation) of 3 runs of 5 queries',
        f'{SNAME}. \\texttt{{employees}} with $10^7$ rows, clustered on \\texttt{{lat}} (10 values); table size {tsz}. Buffer: PostgreSQL \\texttt{{shared\\_buffers}}, '
        'MySQL \\texttt{innodb\\_buffer\\_pool\\_size}, DuckDB \\texttt{memory\\_limit}. Scan: \\texttt{SELECT sum(long) FROM employees}; multipoint: the rows of one value of '
        '\\texttt{lat} (10\\% of the table), aggregated so that no rows are sent to the client. PostgreSQL and DuckDB read through the OS page cache, MySQL does not (\\texttt{O\\_DIRECT}).',
        ['Setting'] + [n for _, n in SYS3], body, 4))

    t = stimes('prefetch')
    body = []
    for sy, n in (('mysql', 'MySQL, full scan'), ('postgres', 'PostgreSQL, bitmap heap scan')):
        labs = [k[1] for k in t if k[0] == sy]
        if labs:
            body.append(f'\\multicolumn{{2}}{{l}}{{\\textit{{{n}}}}} \\\\')
            for l in labs:
                body.append(f'{l.replace("_", chr(92) + "_")} & {cell(t[(sy, l)])} \\\\')
    out.append(table('prefetch', 'Prefetching: cold query time on TPC-H \\texttt{lineitem} ($6 \\times 10^6$ rows), in seconds, mean (standard deviation) of 3 runs',
        f'{SNAME}. Before each run the system is restarted and its files are dropped from the OS page cache. MySQL: \\texttt{{SELECT avg(l\\_discount) FROM lineitem}} '
        'with \\texttt{innodb\\_read\\_ahead\\_threshold} (the number of pages of an extent read in sequence that triggers reading the next extent; 0 is the most aggressive) '
        'or random read-ahead. PostgreSQL 16 prefetches only for bitmap heap scans: \\texttt{avg(l\\_discount)} of the rows with \\texttt{l\\_partkey} $<$ 4000 (2\\% of the rows, '
        'spread over the table) with \\texttt{effective\\_io\\_concurrency}.', ['Setting', 'Time (s)'], body, 2))

    t, mt = stimes('fillfactor'), smetric('fillfactor')
    body = []
    for ff in (100, 75, 50, 25):
        l = f'usage factor {ff}%'
        cells = []
        for sy in ('postgres', 'mysql'):
            sz = mt.get((sy, l, 'table MB'))
            cells += [f'{sz[0]:.0f}' if sz else '--', cell(t.get((sy, l + ', cold'))) or '--', cell(t.get((sy, l + ', warm'))) or '--']
        body.append(f'{ff}\\% & ' + ' & '.join(cells) + ' \\\\')
    out.append(table('fillfactor', 'Usage factor: size of \\texttt{lineitem} ($1.2 \\times 10^6$ rows) and time of a full scan, cold and warm, in seconds, mean (standard deviation) of 3 runs',
        f'{SNAME}. PostgreSQL: \\texttt{{fillfactor}} of the heap. MySQL: \\texttt{{innodb\\_fill\\_factor}}, applied when the clustered index is rebuilt after the load. '
        'Query: \\texttt{SELECT avg(l\\_discount) FROM lineitem}.',
        ['Usage', 'PG MB', 'PG cold', 'PG warm', 'MySQL MB', 'MySQL cold', 'MySQL warm'], body, 7))

path = os.path.join(ROOT, 'historical_tables.tex')
with open(path, 'w') as f:
    f.write('% generated by scripts/historical/make_tables.py\n' + '\n'.join(out))
print('wrote', path)
