#!/usr/bin/env python3
"""Build LaTeX appendix tables and PNG figures from the Caracal experiment CSVs.
Usage: make_tables.py RESULTS_DIR OUT_TEX_SNIPPETS OUT_GRAPH_DIR
Numbers are mean (sample SD) over repetitions, as in the DBTuneSuite papers."""
import csv, glob, os, statistics as st, sys
from collections import defaultdict

R, OUT, G = sys.argv[1:4]
os.makedirs(G, exist_ok=True)
fmt = lambda x: format(round(x), ",")
ms = lambda v: "%s (%s)" % (fmt(st.mean(v)), fmt(st.stdev(v) if len(v) > 1 else 0))

# ---------- YCSB ----------
y = defaultdict(list); ylat = defaultdict(list); yret = defaultdict(int); yfail = defaultdict(int)
for f in [R + "/grid_ycsb_20261204_0231.csv", R + "/grid_pgord_20261204_0314.csv"]:
    for r in csv.DictReader(open(f)):
        k = (r["system"], int(r["table_rows"]), int(r["skew"]), int(r["clients"]))
        y[k].append(float(r["tps"]))
        if r["lat_ms"] not in ("NA", ""): ylat[k].append(float(r["lat_ms"]))
        if r.get("failed") not in (None, "NA", ""): yfail[k] += int(r["failed"])
        if r.get("retried"): yret[k] += int(r["retried"])

out = []
out.append("% ---- Table: YCSB Caracal ----")
out.append(r"""\begin{table}[H]
\centering
\caption{Caracal, small-table update workload: throughput in transactions per second, mean (standard deviation) of 10 runs of 300{,}000 transactions, 8 worker threads.}
\label{tab:ycsb-caracal}
\begin{tabular}{lrr}
\toprule
Table size & Uniform keys ($\theta=0$) & Skewed keys ($\theta=0.9$) \\
\midrule""")
for n in (1000, 10000):
    out.append(r"$10^{%d}$ rows & %s & %s \\" % (len(str(n)) - 1, ms(y[("caracal", n, 0, 8)]), ms(y[("caracal", n, 90, 8)])))
out.append(r"""\bottomrule
\end{tabular}
\end{table}""")

for sysname, label, cap in [("postgres", "tab:ycsb-pg-naive", "PostgreSQL, one \\texttt{UPDATE ... WHERE k = ANY(...)} per transaction (no lock ordering)"),
                            ("postgres_ordered", "tab:ycsb-pg-ordered", "PostgreSQL, rows locked in key order before the update")]:
    out.append(r"""\begin{table}[H]
\centering
\caption{%s: throughput in transactions per second, mean (standard deviation) of 5 runs of 30 seconds, and average latency in milliseconds.}
\label{%s}
\begin{tabular}{llrrr}
\toprule
Table size & Keys & Clients & Throughput & Latency (ms) \\
\midrule""" % (cap, label))
    for n in (1000, 10000):
        for s in (0, 90):
            for i, c in enumerate((2, 8, 10)):
                k = (sysname, n, s, c)
                out.append(r"%s & %s & %d & %s & %.2f \\" % (
                    (r"$10^{%d}$" % (len(str(n)) - 1)) if (s == 0 and i == 0) else "",
                    ("uniform" if s == 0 else r"$\theta=0.9$") if i == 0 else "",
                    c, ms(y[k]), st.mean(ylat[k])))
            if not (n == 10000 and s == 90): out.append(r"\addlinespace")
    out.append(r"""\bottomrule
\end{tabular}
\end{table}""")

# ---------- TPC-C ----------
t = defaultdict(list); tret = defaultdict(list); tp95 = defaultdict(list)
for f in glob.glob(R + "/grid_tpcc_*.csv"):
    final = os.path.basename(f).startswith("grid_tpcc_caracal_")
    for r in csv.DictReader(open(f)):
        if r["system"] == "caracal" and not final: continue
        k = (r["system"], int(r["warehouses"]), r["isolation"], int(r["terminals"]))
        t[k].append(float(r["goodput"]))
        if r["retries"] != "NA": tret[k].append(float(r["retries"]))
        if r["p95_lat_us"] != "NA": tp95[k].append(float(r["p95_lat_us"]) / 1000)

out.append(r"""\begin{table}[H]
\centering
\caption{Caracal, TPC-C: committed transactions per second, mean (standard deviation) of 10 runs of 200{,}000 transactions after one discarded warm-up run, 8 worker threads.}
\label{tab:tpcc-caracal}
\begin{tabular}{rr}
\toprule
Warehouses & Throughput \\
\midrule""")
for w in (1, 2, 4, 8):
    out.append(r"%d & %s \\" % (w, ms(t[("caracal", w, "SERIALIZABLE", 8)])))
out.append(r"""\bottomrule
\end{tabular}
\end{table}""")

out.append(r"""\begin{table}[H]
\centering
\caption{PostgreSQL with BenchBase, TPC-C: committed transactions per second (goodput), mean (standard deviation) of 3 runs of 60 seconds; retries per run (serialization failures retried by BenchBase); 95th percentile latency in milliseconds.}
\label{tab:tpcc-pg}
\begin{tabular}{rlrrrr}
\toprule
Warehouses & Isolation & Terminals & Goodput & Retries/run & p95 (ms) \\
\midrule""")
for w in (1, 2, 4, 8):
    for iso, isoname in (("SERIALIZABLE", "Serializable"), ("READ_COMMITTED", "Read Committed")):
        for i, c in enumerate((2, 8, 10)):
            k = ("postgres", w, iso, c)
            out.append(r"%s & %s & %d & %s & %s & %.1f \\" % (
                str(w) if (iso == "SERIALIZABLE" and i == 0) else "", isoname if i == 0 else "",
                c, ms(t[k]), fmt(st.mean(tret[k])), st.mean(tp95[k])))
    if w != 8: out.append(r"\addlinespace")
out.append(r"""\bottomrule
\end{tabular}
\end{table}""")
open(OUT, "w").write("\n".join(out) + "\n")

# ---------- Figures ----------
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
# Fig 1: YCSB, best configuration of each system per (table, skew)
cats = [(1000, 0), (1000, 90), (10000, 0), (10000, 90)]
labels = [r"$10^3$, uniform", r"$10^3$, $\theta$=0.9", r"$10^4$, uniform", r"$10^4$, $\theta$=0.9"]
fig, axes = plt.subplots(1, 4, figsize=(11, 3.4), sharey=True)
for ax, (n, s), lab in zip(axes, cats, labels):
    clients = [2, 8, 10]
    ax.plot(clients, [st.mean(y[("postgres", n, s, c)]) for c in clients], "o-", label="PostgreSQL, no lock ordering")
    ax.plot(clients, [st.mean(y[("postgres_ordered", n, s, c)]) for c in clients], "s-", label="PostgreSQL, key-order locking")
    ax.axhline(st.mean(y[("caracal", n, s, 8)]), color="black", ls="--", label="Caracal (8 worker threads)")
    ax.set_yscale("log"); ax.set_title(lab, fontsize=10); ax.set_xticks(clients); ax.set_xlabel("PostgreSQL clients")
    ax.grid(True, which="both", alpha=0.3)
axes[0].set_ylabel("Transactions / second (log scale)")
axes[0].legend(fontsize=7.5, loc="lower left")
fig.tight_layout(); fig.savefig(G + "/caracal_ycsb.png", dpi=200); plt.close(fig)
# Fig 2: TPC-C vs warehouses
fig, ax = plt.subplots(figsize=(6.5, 3.6))
ws = [1, 2, 4, 8]
ax.plot(ws, [st.mean(t[("caracal", w, "SERIALIZABLE", 8)]) for w in ws], "k^--", label="Caracal (8 worker threads)")
for iso, mk, nm in (("READ_COMMITTED", "s-", "PostgreSQL, Read Committed"), ("SERIALIZABLE", "o-", "PostgreSQL, Serializable")):
    ax.plot(ws, [st.mean(t[("postgres", w, iso, 8)]) for w in ws], mk, label=nm + ", 8 terminals")
ax.set_xscale("log", base=2); ax.set_xticks(ws); ax.set_xticklabels(ws); ax.set_yscale("log")
ax.set_xlabel("Warehouses (fewer = more contention)"); ax.set_ylabel("Committed transactions / second (log)")
ax.grid(True, which="both", alpha=0.3); ax.legend(fontsize=8)
fig.tight_layout(); fig.savefig(G + "/caracal_tpcc.png", dpi=200); plt.close(fig)
print("ok", OUT)
