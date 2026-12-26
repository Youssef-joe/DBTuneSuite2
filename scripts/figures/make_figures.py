#!/usr/bin/env python3
"""Bar charts (histograms) of the paper, drawn from the paper's own LaTeX tables.

Every bar is read from the table that the figure's caption names, so figures and tables cannot disagree.
Usage: make_figures.py <dir with the .tex files> <main .tex> <out dir>      (needs matplotlib)
"""
import os, re, sys
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.ticker import FuncFormatter

SRC, MAIN, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
TEX = open(os.path.join(SRC, MAIN)).read() + open(os.path.join(SRC, 'historical_tables.tex')).read()
BLUE, ORANGE, AQUA, YELLOW, MAGENTA = '#257de0', '#f47230', '#00b894', '#f2a600', '#ee7fac'
COL = [BLUE, ORANGE, AQUA, YELLOW, MAGENTA]
INK, INK2, GRID = '#191919', '#666666', '#e4e4e4'
plt.rcParams.update({'font.family': 'sans-serif', 'font.sans-serif': ['Helvetica', 'Arial', 'DejaVu Sans'], 'font.size': 8,
                     'text.color': INK, 'axes.labelcolor': INK2, 'xtick.color': INK, 'ytick.color': INK2, 'axes.edgecolor': '#b5b5b5',
                     'axes.linewidth': .6, 'pdf.fonttype': 42, 'axes.titlesize': 8.5, 'axes.titleweight': 'bold'})
MACH = [('Mac', 'Mac'), ('Mint', 'Laptop')]
FLOOR = 'floor'


def num(c):
    """'12.3 (0.4)' -> (12.3, 0.4, '12.3'); '$<$0.0001 (..)' -> (FLOOR, 0, '<0.0001'); '--', 'mem' -> text"""
    c = c.strip()
    if c in ('--', 'mem', 'not run', ''):
        return (None, 0, c)
    m = re.match(r'(\$<\$)?([\d.]+)(?:\s*\((\$<\$)?([\d.]+)\))?', c)
    if not m:
        return (None, 0, '')
    if m[1]:
        return (FLOOR, 0, '<' + m[2])
    return (float(m[2]), 0 if (m[3] or not m[4]) else float(m[4]), m[2])


def table(*labels):
    """[(section title, row label, {column: cell})] of the tables with these labels"""
    out = []
    for lab in labels:
        i = TEX.index('\\label{tab:%s}' % lab)
        body = TEX[i:TEX.index('\\end{tabular}', i)]
        head, sec = None, ''
        for line in body.split('\n'):
            m = re.match(r'\\multicolumn\{\d+\}\{l\}\{\\textit\{(.*)\}\}', line)
            if m:
                sec = m[1]
            elif '&' in line:
                cells = [x.strip() for x in line.rstrip().rstrip('\\').replace(r'\_', '_').split(' & ')]
                if head is None:
                    head = cells
                else:
                    out.append((sec, cells[0], dict(zip(head[1:], map(num, cells[1:])))))
    return out


def get(rows, secs, row, col):
    """the one cell whose section contains all of secs"""
    hit = [r[2][col] for r in rows if all(s in r[0] for s in secs) and r[1] == row]
    assert len(hit) == 1, (secs, row, col, len(hit))
    return hit[0]


def bars(ax, groups, series, cell, log=False, bottom=None, labels=True, fs=6):
    """cell(group, series index) -> (value, sd, text); series: [name]"""
    n = len(series); w = .8 / n
    vals = [cell(g, k)[0] for g in groups for k in range(n)]
    pos = [v for v in vals if v not in (None, FLOOR, 0)]
    if log:
        lo = bottom or 10 ** __import__('math').floor(__import__('math').log10(min(pos)) - .01)
        ax.set_yscale('log'); ax.set_ylim(lo, max(pos) * 6)
    else:
        lo = 0; ax.set_ylim(0, max(c[0] + c[1] for c in (cell(g, k) for g in groups for k in range(n)) if c[0] not in (None, FLOOR)) * (1.22 if labels else 1.08))
    for k, name in enumerate(series):
        for i, g in enumerate(groups):
            v, sd, txt = cell(g, k)
            x = i - .4 + w * (k + .5)
            if v is None:
                if txt == 'mem':
                    ax.annotate('mem', (x, lo), xytext=(0, 2), textcoords='offset points', ha='center', va='bottom', fontsize=fs, color=INK2, rotation=90)
                elif txt == '--' and labels:
                    ax.annotate('n/a', (x, lo), xytext=(0, 2), textcoords='offset points', ha='center', va='bottom', fontsize=fs, color=INK2, rotation=90)
                continue
            top = v
            if v == FLOOR:
                top = lo * 1.35 if log else 0
            if top:
                ax.bar(x, top - lo if log else top, w * .9, bottom=lo if log else 0, color=COL[k], linewidth=0, zorder=2)
            if v != FLOOR and sd and (not log or v - sd > lo):
                ax.errorbar(x, v, yerr=sd, color=INK, lw=.6, capsize=1.3, capthick=.6, zorder=3)
            if labels:
                up = (v + sd) if v != FLOOR else top
                ax.annotate(txt, (x, up), xytext=(0, 1.5), textcoords='offset points', ha='center', va='bottom', fontsize=fs,
                            rotation=90 if n > 2 or len(groups) > 4 else 0)
    ax.set_xlim(-.6, len(groups) - .4); ax.set_xticks(range(len(groups))); ax.set_xticklabels(groups, fontsize=5.8 if len(groups) == 5 and 'MySQL' in groups else 6.5 if len(groups) > 3 else 7.5)
    ax.tick_params(axis='x', length=0); ax.tick_params(axis='y', length=2, width=.5)
    ax.grid(axis='y', color=GRID, lw=.5, zorder=0); ax.set_axisbelow(True); ax.minorticks_off()
    for s in ('top', 'right'):
        ax.spines[s].set_visible(False)
    ax.yaxis.set_major_formatter(FuncFormatter(lambda v, _: '0' if abs(v) < 1e-9 else f'{v:,.0f}' if v >= 1 and v == int(v) else f'{v:g}' if v >= 1e-4 else f'{v:.5f}'))


def finish(fig, series, name, title=None):
    if len(series) > 1:
        h = [plt.Rectangle((0, 0), 1, 1, color=COL[k]) for k in range(len(series))]
        fig.legend(h, series, loc='upper center', ncol=len(series), frameon=False, fontsize=8, handlelength=1, handleheight=1, borderaxespad=0, title=title, title_fontsize=8)
    fig.savefig(os.path.join(OUT, name + '.pdf')); plt.close(fig)
    print(name)


def layout(r, c, h=2.4, top=.84, **kw):
    fig, ax = plt.subplots(r, c, figsize=(5.3, h), squeeze=False, **kw)
    return fig, ax


SYS = ['PostgreSQL', 'MySQL', 'DuckDB', 'Caracal', 'L']


def two(name, tab, size, rows, series, ylab, systems=SYS, log=True, h=2.5, bottom=None):
    """one panel per machine, one group per system, one bar per tuning choice"""
    t = table(*tab)
    fig, ax = layout(1, 2, h, sharey=True)
    lim = []
    for a, (key, title) in zip(ax[0], MACH):
        bars(a, systems, series, lambda s, k: get(t, (key, size), rows[k], s), log=log, bottom=bottom)
        a.set_title(title); lim.append(a.get_ylim())
    ax[0][0].set_ylim(min(l[0] for l in lim) if log else 0, max(l[1] for l in lim))
    ax[0][0].set_ylabel(ylab)
    fig.tight_layout(rect=(0, 0, 1, .92)); finish(fig, series, name)


LI = '11{,}997{,}996'
LOGS = 'Response time (s, log scale)'
two('fig_clustered', ['p1-clustered'], '$10^7$', ['Point, clustered', 'Point, non-clustered', 'Point, no index'],
    ['Clustered index', 'Non-clustered index', 'No index'], LOGS, bottom=1e-4, h=2.7)
two('fig_loop', ['p1-loop'], LI, ['No loop (one statement)', 'Loop in a stored procedure'], ['One statement', 'Loop in a stored procedure'], LOGS, ['PostgreSQL', 'MySQL'], h=2.2)
two('fig_retrieve', ['p1-retrieve'], LI, ['All columns', 'Needed columns'], ['All columns', 'Only the needed columns'], LOGS)
two('fig_correlated', ['p1-correlated'], '$10^7$', ['Correlated subquery', 'Temporary table / derived table'], ['Correlated subquery', 'Rewritten with a temporary or derived table'], LOGS, bottom=1e-4)
two('fig_vp', ['p1-vpscan'], '$10^7$', [r'Unpartitioned, \texttt{id, balance}', r'Partitioned, \texttt{id, balance}'], ['One table', 'Vertically partitioned'], LOGS, bottom=1e-2)
two('fig_denorm', ['p1-denorm'], LI, ['Normalized', 'Denormalized'], ['Normalized (join)', 'Denormalized'], 'Response time (s)', log=False)
two('fig_matview', ['hist-matview'], '$10^7$', ['Query on the join', 'Query on the materialized view'], ['Query on the join', 'Query on the materialized view'], LOGS, bottom=1e-4)
two('fig_approx', ['hist-approx'], '$10^7$', ['Q1, full data', r'Q1, 10\% sample', r'Q1, 1\% sample'], ['Full data', '10% sample', '1% sample'], LOGS, bottom=1e-4, h=2.7)
two('fig_superlin', ['hist-superlin'], '$10^7$', ['Insert, then delete', 'Small batches', 'Outer join'], ['Insert, then delete', 'Small batches', 'Outer join'], LOGS, ['PostgreSQL', 'MySQL', 'DuckDB'], h=2.6)

# scan versus index: one panel per system (Mac)
t = table('p1-scanrange')
fig, ax = layout(1, 5, 2.2)
for a, s in zip(ax[0], SYS):
    bars(a, ['1', '5', '10', '20', '40'], ['i', 's'], lambda g, k: get(t, ('Mac', '$10^7$'), f'{g}\\%, {("index", "scan")[k]}', s), labels=False)
    a.set_title(s); a.set_xlabel('% of rows')
ax[0][0].set_ylabel('Response time (s)')
fig.tight_layout(rect=(0, 0, 1, .92), w_pad=.4); finish(fig, ['Index', 'Scan'], 'fig_scanrange')

# bulk loading: the table lists systems as rows
t = table('p1-bulk')
fig, ax = layout(1, 2, 2.5, sharey=True)
S = ['Direct path', 'Batch', 'Row-by-row']
for a, (key, title) in zip(ax[0], MACH):
    bars(a, SYS[:3], S, lambda s, k: get(t, (key, '120{,}515'), s, S[k]), log=True, bottom=.1); a.set_title(title)
ax[0][0].set_ylim(.1, 5000); ax[0][0].set_ylabel('Load time (s, log scale)')
fig.tight_layout(rect=(0, 0, 1, .92)); finish(fig, ['Direct path', 'Batches of 100 rows', 'Row by row'], 'fig_bulk')

# taxi: queries as groups, systems as series
t = table('taxi')
fig, ax = layout(1, 2, 2.7, sharey=True)
for a, (key, title) in zip(ax[0], MACH):
    bars(a, ['Q1', 'Q2', 'Q3', 'Q4'], SYS, lambda q, k: get(t, (key, '$10^7$'), q, SYS[k]), log=True, bottom=1e-4, fs=5.5); a.set_title(title)
ax[0][0].set_ylim(1e-4, 300); ax[0][0].set_ylabel(LOGS)
fig.tight_layout(rect=(0, 0, 1, .92)); finish(fig, SYS, 'fig_taxi')

# counters: machine x system, threads as groups
t = table('hist-counter')
fig, ax = layout(2, 3, 3.7)
for r, (key, title) in enumerate(MACH):
    for c, s in enumerate(SYS[:3]):
        a = ax[r][c]
        bars(a, ['1', '2', '4', '8'], ['a', 'b'], lambda g, k: get(t, (key,), f'{("System counter", "Ad hoc counter table")[k]}, {g} thread{"" if g == "1" else "s"}', s), labels=False)
        a.set_title(f'{s}, {title}')
        if r: a.set_xlabel('Threads')
    ax[r][0].set_ylabel('Transactions/s')
fig.tight_layout(rect=(0, 0, 1, .94)); finish(fig, ['System counter', 'Counter table'], 'fig_counter')

# group commit
t = table('hist-groupcommit')
fig, ax = layout(1, 2, 2.6)
G = [('No delay (default)', 'No delay\n(default)'), (r'Delay of 100 $\mu$s', 'Delay\n100 µs'), (r'Delay of 1000 $\mu$s', 'Delay\n1000 µs'), ('No wait for the log', 'No wait\nfor the log')]
T = ['1 thread', '4 threads', '16 threads']
for a, s in zip(ax[0], SYS[:2]):
    d = {b: x for x, b in G}
    bars(a, [b for _, b in G], T, lambda g, k: get(t, (), f'{d[g]}, {T[k]}', s)); a.set_title(s); a.set_ylim(0, a.get_ylim()[1] * 1.12)
ax[0][0].set_ylabel('Transactions/s')
fig.tight_layout(rect=(0, 0, 1, .92)); finish(fig, T, 'fig_groupcommit')

# buffer size
t = table('hist-bufsize')
fig, ax = layout(1, 3, 2.1)
B = ['64MB', '128MB', '256MB', '512MB', '1GB', '2GB']
for a, s in zip(ax[0], SYS[:3]):
    bars(a, B, ['x'], lambda g, k: get(t, (), f'Scan query, buffer {g}', s), labels=False); a.set_title(s); a.tick_params(axis='x', labelsize=6.5)
    a.set_xticklabels([b[:-2] + '\n' + b[-2:] for b in B])
ax[0][0].set_ylabel('Scans per second'); ax[0][1].set_xlabel('Buffer size')
fig.tight_layout(); finish(fig, ['x'], 'fig_bufsize')

# usage factor
t = table('hist-fillfactor')
fig, ax = layout(1, 2, 2.2, sharey=True)
for a, s, p in zip(ax[0], SYS[:2], ('PG', 'MySQL')):
    bars(a, ['100%', '75%', '50%', '25%'], ['c', 'w'], lambda g, k: get(t, (), g.replace('%', r'\%'), f'{p} {("cold", "warm")[k]}')); a.set_title(s); a.set_xlabel('Usage factor')
ax[0][0].set_ylim(0, 2.8); ax[0][0].set_ylabel('Scan time (s)')
fig.tight_layout(rect=(0, 0, 1, .9)); finish(fig, ['Cold (read from disk)', 'Warm (in memory)'], 'fig_fillfactor')
