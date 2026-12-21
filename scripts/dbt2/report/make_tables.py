#!/usr/bin/env python3
"""LaTeX tables for Part I from the per-machine results.

Reads results/part1_per_machine/<machine>/results_10_<E>/ (CSV columns dbms,label,iteration,
execution_time,response_time; labels of the vertical-partitioning scripts contain unquoted commas and
newlines, so rows are parsed by their three trailing numeric fields), drops iteration 1, and writes
  results/part1_per_machine/part1_tables.tex   one table per experiment: mean (SD) response time in s
  results/part1_per_machine/part1_cells.csv    every cell, for the text
Usage: make_tables.py [results/part1_per_machine]
"""
import csv, glob, math, os, re, statistics, sys

ROOT = sys.argv[1] if len(sys.argv) > 1 else 'results/part1_per_machine'
QDIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'vertical_partition_point', 'queries')
MACHINES = [('mac_container', 'Mac (Linux container, 8 CPUs, 21.5 GB)'),
            ('mint_laptop', 'Mint laptop (4 cores / 8 threads, 7.5 GB)')]
SIZES = ['10_5', '10_7']
# TABLE_LABELS=lineitem: the rerun at the first paper's lineitem sizes (rerun_tpch_sizes.sh)
SIZE_LABEL = {}
NOMEM_EXTRA = set()
if os.environ.get('TABLE_LABELS') == 'lineitem':
    for e in ('loop', 'retrieve', 'denorm'):
        SIZE_LABEL[(e, '10_5')] = '120{,}515 \\texttt{lineitem} rows'
        SIZE_LABEL[(e, '10_7')] = '11{,}997{,}996 \\texttt{lineitem} rows'
    # 11,997,996 lineitem rows do not fit in Caracal's 3 GB of huge pages on the laptop
    for e in ('retrieve', 'denorm'):
        for c in ('caracal', 'caracal_native'):
            NOMEM_EXTRA.add(('mint_laptop', '10_7', c, e))
SYS = ['postgres', 'mysql', 'duckdb', 'caracal', 'caracal_native', 'l']
SYSNAME = {'postgres': 'PostgreSQL', 'mysql': 'MySQL', 'duckdb': 'DuckDB', 'caracal': 'Caracal SQL',
           'caracal_native': 'Caracal native', 'l': 'L'}
# cells that are missing because the experiment did not fit in memory on that machine
NOMEM = {('mint_laptop', '10_7', 'caracal', 'denorm'), ('mint_laptop', '10_7', 'caracal_native', 'denorm'),
         ('mint_laptop', '10_7', 'caracal', 'vpscan'), ('mint_laptop', '10_7', 'caracal_native', 'vpscan'),
         ('mint_laptop', '10_7', 'caracal', 'vppoint'), ('mint_laptop', '10_7', 'caracal_native', 'vppoint'),
         ('mint_laptop', '10_7', 'l', 'vpscan'), ('mint_laptop', '10_7', 'l', 'vppoint')}
for m, _ in MACHINES:
    for h in ('hashpoint', 'hashmulti', 'hashrange'):
        NOMEM.add((m, '10_7', 'mysql', h))
NOMEM |= NOMEM_EXTRA
# CARACAL_NATIVE_ONLY=1: Caracal as it is built (queries as C++ plans over its storage), without the SQL front end
if os.environ.get('CARACAL_NATIVE_ONLY') == '1':
    SYS.remove('caracal')
    SYSNAME['caracal_native'] = 'Caracal'

ROW = re.compile(r'^(?P<dbms>[^,\n]+),(?P<label>.*),(?P<it>\d+),(?P<ex>[-\d.eE]+|nan),(?P<rt>[-\d.eE]+|nan)$', re.S)

def read(path):
    """[(dbms, label, iteration, response_time)] with multi-line labels joined."""
    out, buf = [], []
    with open(path, errors='replace') as f:
        lines = f.read().split('\n')[1:]
    for line in lines:
        buf.append(line)
        m = ROW.match('\n'.join(buf))
        if m:
            try:
                out.append((m['dbms'], m['label'].strip(), int(m['it']), float(m['rt'])))
            except ValueError:
                pass
            buf = []
    return out

_cache = {}
def rows_of(machine, size, pattern):
    key = (machine, size, pattern)
    if key not in _cache:
        rs = []
        for p in sorted(glob.glob(f'{ROOT}/{machine}/results_{size}/{pattern}', recursive=True)):
            if '/work/' not in p:
                rs += read(p)
        _cache[key] = rs
    return _cache[key]

def norm(s):
    return ' '.join(s.split())

def cell(machine, size, sel):
    """sel = (glob, dbms, label regex or callable); returns (mean, sd, n) over iterations >= 2, pooled."""
    pattern, dbms, lab = sel
    test = lab if callable(lab) else (lambda l, r=re.compile(lab): r.fullmatch(l) is not None)
    v = [t for d, l, it, t in rows_of(machine, size, pattern) if d == dbms and it >= 2 and test(l)]
    v = [t for t in v if not math.isnan(t)]
    if not v:
        return None
    return statistics.mean(v), (statistics.stdev(v) if len(v) > 1 else 0.0), len(v)

def esc(s):
    return re.escape(s)

def sql3(d, label, files='*.csv', systems=('postgres', 'mysql', 'duckdb')):
    """the same directory and label in PostgreSQL, MySQL and DuckDB"""
    return {s: (f'{s}/{d}/**/{files}', s, esc(label)) for s in systems}
PM = ('postgres', 'mysql')

def car(f, label, native=True):
    r = {'caracal': (f'caracal/{f}', 'caracal', label)}
    if native:
        r['caracal_native'] = (f'caracal/{f}', 'caracal_native', label)
    return r

def l(f, label):
    return {'l': (f'l/{f}', 'l', label)}

def merge(*ds):
    out = {}
    for d in ds:
        out.update(d)
    return out

def vp_query(kind, frac):
    with open(os.path.join(QDIR, kind, f'{frac}.txt')) as f:
        q = norm(f.read())
    return lambda label: norm(label) == q

E = []  # (id, title, caption note, [(row label, {sys: sel})])
E.append(('clustered', 'Clustered, non-clustered, and no index',
  'Point query on \\texttt{ssnum} and range query on \\texttt{ssnum}. For Caracal, ``clustered\'\' is the '
  'primary-key index; for L, ``clustered\'\' is a table sorted on the column and ``non-clustered\'\' a '
  'grouped (hashed) attribute on a copy of the column.',
  [('Point, clustered', merge(sql3('clustered_nonclustered_noIndex/point', 'clustered'),
                              car('caracal_clustered_*.csv', 'point_clustered'), l('l_clustered_*.csv', 'point_sorted'))),
   ('Point, non-clustered', merge(sql3('clustered_nonclustered_noIndex/point', 'non-clustered'),
                                  l('l_clustered_*.csv', 'point_grouped'))),
   ('Point, no index', merge(sql3('clustered_nonclustered_noIndex/point', 'noindex'),
                             car('caracal_clustered_*.csv', 'point_noindex'), l('l_clustered_*.csv', 'point_noindex'))),
   ('Range, clustered', merge(sql3('clustered_nonclustered_noIndex/range', 'clustered'),
                              car('caracal_clustered_*.csv', 'range_clustered'), l('l_clustered_*.csv', 'range_sorted'))),
   ('Range, non-clustered', sql3('clustered_nonclustered_noIndex/range', 'non-clustered')),
   ('Range, no index', merge(sql3('clustered_nonclustered_noIndex/range', 'noindex'),
                             car('caracal_clustered_*.csv', 'range_noindex'), l('l_clustered_*.csv', 'range_noindex')))]))
E.append(('covering', 'Covering indexes', '',
  [(r, sql3('covering_index', lab)) for r, lab in
   [('Covering, key columns in query order', 'ordered covering'),
    ('Covering, key columns in another order', 'unordered covering'),
    ('Non-covering, non-clustered', 'non-clustered non-covering')]]))
E.append(('hash', 'Hash versus B+tree indexes',
  'MySQL uses a \\texttt{MEMORY} table for this experiment; with $10^7$ rows it does not fit in memory on either machine.',
  [(f'{t.capitalize()}, {name}', {s: (f'{s}/{d}/**/*.csv', s, esc(lab)) for s in ('postgres', 'mysql')})
   for d, t in [('hash_vs_btree_point', 'point'), ('hash_vs_btree_multipoint', 'multipoint'), ('hash_vs_btree_range', 'range')]
   for name, lab in [('no index', 'no_index'), ('hash', 'hash_index'), ('B+tree', 'btree_index')]]))
E.append(('scanrange', 'Scan versus index by fraction of the table accessed (range query)',
  'The index is non-clustered in PostgreSQL, MySQL, and DuckDB, the primary key in Caracal, and a sorted copy of the table in L.',
  [row for p in (1, 5, 10, 20, 40) for row in [
    (f'{p}\\%, index', merge(sql3('fraction_scan_win/range', f'non-clustered_{p}pct'),
                            car('caracal_scanrange_*.csv', f'key_{p}pct'), l('l_scanrange_*.csv', f'sorted_{p}pct'))),
    (f'{p}\\%, scan', merge(sql3('fraction_scan_win/range', f'noindex_{p}pct'),
                           car('caracal_scanrange_*.csv', f'noindex_{p}pct'), l('l_scanrange_*.csv', f'noindex_{p}pct')))]]))
E.append(('multipoint', 'Scan versus index by fraction of the table accessed (multipoint query)',
  'Each value pools the five query values of the first paper (50 runs). The index is non-clustered in PostgreSQL, MySQL, and DuckDB, '
  'a secondary key (\\texttt{(c, id)}) in Caracal, and a grouped attribute in L.',
  [row for p in (1, 5, 10, 20) for row in [
    (f'{p}\\%, index', merge(sql3('fraction_scan_win/multipoint', f'non-clustered_{p}pct'),
                            car('caracal_multipoint_*.csv', f'key_{p}pct_v\\d'), l('l_multipoint_*.csv', f'grouped_{p}pct_v\\d'))),
    (f'{p}\\%, scan', merge(sql3('fraction_scan_win/multipoint', f'noindex_{p}pct'),
                           car('caracal_multipoint_*.csv', f'noindex_{p}pct_v\\d'), l('l_multipoint_*.csv', f'noindex_{p}pct_v\\d')))]]))
E.append(('smalltable', 'Index on a small table under concurrent updates and searches',
  'Total time of the Python client with 2 or 10 processes; 9 runs after the first.',
  [(f'{op.capitalize()}, {n} processes, {name}',
    {s: (f'python/{s}_index_small_{op}_{n}process.csv', s, lab) for s in ('postgres', 'mysql')})
   for op in ('update', 'search') for n in (2, 10)
   for name, lab in [('scan', 'scan'), ('non-clustered', 'nonclustered'), ('clustered', 'clustered')]
   if not (op == 'search' and n == 2 and lab == 'clustered')]))  # the 2-process search has no clustered variant
E.append(('loop', 'Looping in stored procedures',
  'PostgreSQL and MySQL: 199 lookups on \\texttt{lineitem.l\\_partkey} in one statement or in a stored-procedure loop. '
  'L: the same 199 lookups looped on the server (\\texttt{each}) or sent one by one from the client.',
  [('No loop (one statement)', sql3('looping_in_stored_procedures', 'Without Loop', systems=PM)),
   ('Loop in a stored procedure', sql3('looping_in_stored_procedures', 'With Loop', systems=PM)),
   ('Loop on the server', l('l_loop_*.csv', esc('loop on the server (each)'))),
   ('Loop in the client', l('l_loop_*.csv', esc('loop in the client')))]))
E.append(('cursor', 'Looping with cursors', '',
  [('Without cursor', sql3('loop_with_cursor', 'Without cursor', systems=PM)),
   ('With cursor, rows sent to the client', sql3('loop_with_cursor', 'With cursor', systems=PM)),
   ('With cursor, rows kept in the server', sql3('loop_with_cursor', 'With cursor (rows kept in server)', systems=('postgres',)))]))
E.append(('retrieve', 'Retrieving only the needed columns', 'Query on \\texttt{lineitem}.',
  [(r, merge(sql3('retrieve_needed_columns', lab), car('caracal_retrieve_*.csv', esc(lab)), l('l_retrieve_*.csv', esc(lab))))
   for r, lab in [('All columns', 'All Columns'), ('Needed columns', 'Needed Columns')]]))
E.append(('distinct', 'Eliminating an unneeded \\texttt{DISTINCT}', '',
  [('With \\texttt{DISTINCT}', merge(sql3('unneeded_distinct_eliminate', 'With Distinct'),
                                      car('caracal_distinct_*.csv', 'With DISTINCT'), l('l_distinct_*.csv', 'With DISTINCT'))),
   ('Without \\texttt{DISTINCT}', merge(sql3('unneeded_distinct_eliminate', 'Without Distinct'),
                                         car('caracal_distinct_*.csv', 'Without DISTINCT'), l('l_distinct_*.csv', 'Without DISTINCT')))]))
E.append(('correlated', 'Correlated subqueries',
  'The derived-table form is the first paper\'s temporary table written as a join with a derived table (Caracal and L have no '
  'temporary tables). For Caracal and L, the correlated-subquery row is the subquery as written: Caracal\'s plan scans the table '
  'again for each employee (a nested loop), and L evaluates the subquery once per row with \\texttt{each}. The last row is the q idiom for the same query (L only).',
  [('Correlated subquery', merge(sql3('correlated_subquery', 'Correlated Subquery'), car('caracal_correlated_*.csv', 'Correlated'),
                                 l('l_correlated_*.csv', esc('Correlated (per-row subquery with each)')))),
   ('Temporary table / derived table', merge(sql3('correlated_subquery', 'Using Temporary Table'),
                                             car('caracal_correlated_*.csv', esc('Join with derived table')),
                                             l('l_correlated_*.csv', esc('Join with derived table')))),
   ('\\texttt{WITH} clause', merge(sql3('correlated_subquery', 'Using WITH Clause'), car('caracal_correlated_*.csv', 'WITH clause', False))),
   ('Per-group maximum (q \\texttt{update by})', l('l_correlated_*.csv', esc('per-group max (update by)')))]))
E.append(('triggers', 'Aggregate maintenance with triggers',
  'Time per query of the first paper\'s mix (110 queries per setting).',
  [(r, {s: (f'{s}/Aggregate_Maintenance_triggers*/**/*.csv', s, lab) for s in ('postgres', 'mysql')})
   for r, lab in [('Vendor totals, with trigger', 'with_trigger_vendor'), ('Vendor totals, without trigger', 'without_trigger_vendor'),
                  ('Store totals, with trigger', 'with_trigger_store'), ('Store totals, without trigger', 'without_trigger_store')]]))
E.append(('vpscan', 'Vertical partitioning: scans',
  'The ``big\'\' table of each run: $10^5$ rows in the $10^5$ run and $10^6$ rows in the $10^7$ run. '
  '\\texttt{account1} holds \\texttt{(id, balance)} and \\texttt{account2} the other columns. '
  'L cannot return all columns of the $10^6$-row table to a client: the result exceeds the 2 GB limit of a q message.',
  [('Unpartitioned, all columns', merge({s: (f'{s}/vertical_partition_scan/**/*.csv', s, esc('SELECT * FROM account;')) for s in ('postgres', 'mysql')},
                                         {'duckdb': ('duckdb/vertical_partition_scan/**/duckdb_big_vp_scan.csv', 'duckdb', 'without_vp_all_fields')},
                                         car('caracal_vpscan_*.csv', 'account all columns'), l('l_vpscan_*.csv', 'account all columns'))),
   ('Unpartitioned, \\texttt{id, balance}', merge({s: (f'{s}/vertical_partition_scan/**/*.csv', s, esc('SELECT id, balance FROM account;')) for s in ('postgres', 'mysql')},
                                                  {'duckdb': ('duckdb/vertical_partition_scan/**/duckdb_big_vp_scan.csv', 'duckdb', 'without_vp_partial_fields')},
                                                  car('caracal_vpscan_*.csv', 'account id balance'), l('l_vpscan_*.csv', 'account id balance'))),
   ('Partitioned, all columns (join)', merge({s: (f'{s}/vertical_partition_scan/**/*.csv', s, lambda x: norm(x).startswith('Select account1.id, balance, homeaddress')) for s in ('postgres', 'mysql')},
                                              {'duckdb': ('duckdb/vertical_partition_scan/**/duckdb_big_vp_scan.csv', 'duckdb', 'with_vp_all_fields')},
                                              car('caracal_vpscan_*.csv', 'account1 join account2 all columns'),
                                              l('l_vpscan_*.csv', 'account1 join account2 all columns'))),
   ('Partitioned, \\texttt{id, balance}', merge({s: (f'{s}/vertical_partition_scan/**/*.csv', s, esc('SELECT id, balance FROM account1;')) for s in ('postgres', 'mysql')},
                                                {'duckdb': ('duckdb/vertical_partition_scan/**/duckdb_big_vp_scan.csv', 'duckdb', 'with_vp_partial_fields')},
                                                car('caracal_vpscan_*.csv', 'account1 id balance'), l('l_vpscan_*.csv', 'account1 id balance')))]))
E.append(('vppoint', 'Vertical partitioning: point queries',
  'Time for 100 point queries, of which the given percentage needs only \\texttt{id} and \\texttt{balance} and the others need all columns (on the partitioned schema, a join of \\texttt{account1} and \\texttt{account2}); table sizes as in Table~\\ref{tab:p1-vpscan}.',
  [(f'{"Partitioned" if w == "with_vp" else "Unpartitioned"}, {n[1:]}\\%',
    merge({s: (f'{s}/vertical_partition_point/**/*.csv', s, vp_query(w, n)) for s in ('postgres', 'mysql')},
          {'duckdb': ('duckdb/vertical_partition_point/**/*.csv', 'duckdb', esc(f'queries/{w}/{n}.txt'))},
          car('caracal_vppoint_*.csv', f'{w}_{n}'), l('l_vppoint_*.csv', f'{w}_{n}')))
   for w in ('without_vp', 'with_vp') for n in ('n0', 'n20', 'n40', 'n60', 'n80', 'n100')]))
E.append(('denorm', 'Denormalization',
  'Query on \\texttt{lineitem} for the suppliers of one region, on the normalized schema (join with \\texttt{supplier}, '
  '\\texttt{nation}, and \\texttt{region}) and on a denormalized \\texttt{lineitem} that carries the region.',
  [('Normalized', merge(sql3('denormalization', 'Without Denormalization'), car('caracal_denorm_*.csv', 'Normalized'), l('l_denorm_*.csv', 'Normalized'))),
   ('Denormalized', merge(sql3('denormalization', 'With Denormalization'), car('caracal_denorm_*.csv', 'Denormalized'), l('l_denorm_*.csv', 'Denormalized')))]))

def fmt(x):
    if x == 0:
        return '0'
    if x < 0.0001:
        return '$<$0.0001'
    for lim, f in ((100, '%.0f'), (10, '%.1f'), (1, '%.2f'), (0.01, '%.3f')):
        if x >= lim:
            return f % x
    return '%.4f' % x

def main():
    tex, cells = [], []
    for eid, title, note, rows in E:
        used = [s for s in SYS if any(s in sel for _, sel in rows)]
        # a table with more than about 34 rows does not fit on a page: one table per machine
        groups = [MACHINES] if len(rows) * len(MACHINES) * len(SIZES) <= 34 else [[m] for m in MACHINES]
        for gi, group in enumerate(groups):
            part = '' if len(groups) == 1 else f' This table: {group[0][1].split(" (")[0]}.'
            tex.append('\\begin{table}[H]\n\\centering')
            if gi == 0:
                tex.append(f'\\caption{{{title}: response time in seconds, mean (standard deviation) of 10 runs after the first, '
                           f'per machine and size.{part} {note} ``--\'\': does not apply; ``mem\'\': did not fit in memory.}}')
                tex.append(f'\\label{{tab:p1-{eid}}}')
            else:
                tex.append(f'\\caption{{{title} (continued):{part}}}')
                tex.append(f'\\label{{tab:p1-{eid}-{gi}}}')
            tex.append('\\footnotesize\n\\resizebox{\\textwidth}{!}{%')
            tex.append('\\begin{tabular}{l' + 'r' * len(used) + '}\n\\toprule')
            tex.append('Setting & ' + ' & '.join(SYSNAME[s] for s in used) + ' \\\\')
            for m, mname in group:
                for size in SIZES:
                    sz = SIZE_LABEL.get((eid, size)) or {'10_5': '$10^5$ rows', '10_7': '$10^7$ rows'}[size]
                    tex.append(f'\\midrule\n\\multicolumn{{{len(used) + 1}}}{{l}}{{\\textit{{{mname}, {sz}}}}} \\\\')
                    for rl, sel in rows:
                        out = []
                        for s in used:
                            if s not in sel:
                                out.append('--'); continue
                            key = eid if eid != 'hash' else {'Point': 'hashpoint', 'Multipoint': 'hashmulti', 'Range': 'hashrange'}[rl.split(',')[0]]
                            c = cell(m, size, sel[s])
                            if c is None:
                                out.append('mem' if (m, size, s, key) in NOMEM else 'n/a')
                                cells.append([eid, m, size, rl, s, '', '', 0]); continue
                            out.append(f'{fmt(c[0])} ({fmt(c[1])})')
                            cells.append([eid, m, size, rl, s, c[0], c[1], c[2]])
                        tex.append(rl + ' & ' + ' & '.join(out) + ' \\\\')
            tex.append('\\bottomrule\n\\end{tabular}}\n\\end{table}\n')
    with open(f'{ROOT}/part1_tables.tex', 'w') as f:
        f.write('% Generated by scripts/dbt2/report/make_tables.py; do not edit by hand.\n' + '\n'.join(tex))
    with open(f'{ROOT}/part1_cells.csv', 'w', newline='') as f:
        w = csv.writer(f); w.writerow(['experiment', 'machine', 'size', 'setting', 'system', 'mean_s', 'sd_s', 'n'])
        w.writerows(cells)
    missing = [c for c in cells if c[7] == 0]
    print(len(cells), 'cells,', len(missing), 'missing')
    for c in missing:
        print('  missing', *c[:5])

if __name__ == '__main__':
    main()
