#!/usr/bin/env python3
"""The first paper's query experiments on L (https://lv1.sh), translated to q.

An L server holds the tables (load.q); this client sends each query over the q IPC protocol,
waits for the whole result, and times the round trip, 11 runs per query, as the first paper's
base scripts do for the SQL systems. Output: "l,label,iteration,execution_time,response_time"
(execution_time is the server's own time for the query, from \\t; response_time is the client's).

Usage:
  l -p 5001 -s 8 -q &            (on the same machine; -s = secondary threads)
  python3 run_l.py <E> <data_dir> <out_dir> [experiment ...]
Experiments: clustered scanrange multipoint retrieve denorm distinct correlated vpscan vppoint loop
Data layout: as scripts/caracal/sql/run_caracal_sql.sh.
"""
import os
import socket
import struct
import sys
import time

HOST, PORT = os.environ.get("L_HOST", "localhost"), int(os.environ.get("L_PORT", "5001"))
RUNS = int(os.environ.get("RUNS", "11"))
HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPTS = os.path.dirname(HERE)


class QConn:
    """Minimal q IPC client: sync string queries; the reply is read whole and decoded only for errors."""

    def __init__(self, host, port):
        self.s = socket.create_connection((host, port))
        self.s.sendall(b"dbtune:\x03\x00")
        if len(self.s.recv(1)) != 1:
            raise RuntimeError("handshake refused")

    def _recv(self, n):
        buf = bytearray()
        while len(buf) < n:
            chunk = self.s.recv(min(n - len(buf), 1 << 20))
            if not chunk:
                raise RuntimeError("connection closed")
            buf += chunk
        return bytes(buf)

    def query(self, q):
        data = q.encode()
        payload = struct.pack("<bbi", 10, 0, len(data)) + data
        self.s.sendall(struct.pack("<bbbbi", 1, 1, 0, 0, 8 + len(payload)) + payload)
        hdr = self._recv(8)
        size = struct.unpack("<i", hdr[4:8])[0]
        body = self._recv(size - 8)
        if hdr[2] == 0 and body[:1] == b"\x80":  # error (uncompressed reply)
            raise RuntimeError("q error: " + body[1:].split(b"\x00")[0].decode())
        return body


def q_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def experiments(E, D):
    tpch = f"{D}/{'tpch_small' if E == 5 else 'tpch_big'}"
    exps = {}
    exps["clustered"] = (
        [f"loadSsnum[{q_str(f'{D}/ssnum/employeesindex_10_{E}.csv')}]"],
        [("point_sorted", "select from employee_ssnum where ssnum={v1}"),
         ("point_grouped", "select from employee_ssnum where ssnumpermuted1={v1}"),
         ("point_noindex", "select from employee_ssnum where ssnumpermuted2={v1}"),
         ("range_sorted", "select from employee_ssnum where ssnum within {v1} {v2}"),
         ("range_noindex", "select from employee_ssnum where ssnumpermuted2 within {v1} {v2}")])
    f = f"{D}/index/employeesindex_10_{E}.csv"
    mx = 0
    if os.path.exists(f):
        with open(f) as fh:
            next(fh)
            for line in fh:
                mx = max(mx, int(line.split(",")[5]))
    rng = mx - 100
    qs = []
    for pct in (1, 5, 10, 20, 40):
        X = rng * pct // 100 + 100
        qs += [(f"sorted_{pct}pct", f"select from employee_h2 where hundreds2<{X}"),
               (f"noindex_{pct}pct", f"select from employee where longitude<{X}")]
    exps["scanrange"] = ([f"loadEmployee[{q_str(f)}]"], qs)
    qs = []
    for c, p in (("onepercent", 1), ("fivepercent", 5), ("tenpercent", 10), ("twentypercent", 20)):
        for v in range(1, 6):
            qs += [(f"grouped_{p}pct_v{v}", f"select from scanwin_multipoint where {c}1={v}"),
                   (f"noindex_{p}pct_v{v}", f"select from scanwin_multipoint where {c}2={v}")]
    exps["multipoint"] = ([f"loadScanwin[{q_str(f'{D}/scanwin_multipoint_10_{E}.csv')}]"], qs)
    exps["retrieve"] = (
        [f"loadLineitem[{q_str(tpch + '/lineitem.tbl')}]"],
        [("All Columns", "select from lineitem"),
         ("Needed Columns", "select l_orderkey,l_partkey,l_suppkey,l_shipdate,l_commitdate from lineitem")])
    exps["denorm"] = (
        [f"loadTpchSmall[{q_str(tpch)}]", f"loadLineitem[{q_str(tpch + '/lineitem.tbl')}]", "makeDenormalized[]"],
        [("Normalized", "normalizedEurope[]"),
         ("Denormalized", "select from lineitemdenormalized where r_region=`EUROPE")])
    sd = (f"loadStudentTechdept[{q_str(f'{D}/employees_uniform_10_4.csv')};"
          f"{q_str(f'{D}/techdept_uniform_10_4.csv')}]")
    exps["distinct"] = (
        [sd],
        [("With DISTINCT", "select distinct ssnum from ej[`dept;employee;techdept]"),
         ("Without DISTINCT", "select ssnum from ej[`dept;employee;techdept]")])
    exps["correlated"] = (
        [sd],
        [("Correlated (per-row subquery with each)", "select ssnum from employee where salary={[d] exec max salary from employee where dept=d} each dept"),
         ("per-group max (update by)", "select ssnum from (update m:max salary by dept from employee) where salary=m"),
         ("Join with derived table", "select ssnum from (employee lj select bigsalary:max salary by dept from employee) where salary=bigsalary")])
    acc = (f"loadAccount[{q_str(f'{D}/account_10_{E}.csv')};{q_str(f'{D}/account1_10_{E}.csv')};"
           f"{q_str(f'{D}/account2_10_{E}.csv')}]")
    exps["vpscan"] = (
        [acc],
        [("account all columns", "select from account"),
         ("account id balance", "select id,balance from account"),
         ("account1 id balance", "select id,balance from account1"),
         ("account1 join account2 all columns", "select from account1 ij 1!account2")])
    qs = []
    import re
    for frac in ("n0", "n20", "n40", "n60", "n80", "n100"):
        for vp in ("without_vp", "with_vp"):
            ids = re.findall(r"=\s*(\d+)\s*;", open(f"{SCRIPTS}/vertical_partition_point/queries/{vp}/{frac}.txt").read())
            if vp == "without_vp":
                block = [f"select from account where id={i}" for i in ids]
            else:
                block = [f"(select from account1 where id={i}) lj 1!select from account2 where id={i}" for i in ids]
            qs.append((f"{vp}_{frac}", block))
    exps["vppoint"] = ([acc], qs)
    exps["loop"] = (
        [f"loadLineitem[{q_str(tpch + '/lineitem.tbl')}]"],
        [("loop on the server (each)", "{select from lineitem where l_partkey=x} each 1+til 199"),
         ("loop in the client", [f"select from lineitem where l_partkey={i}" for i in range(1, 200)])])
    # NYC Taxi Q1-Q4 (scripts/nyc_taxi); Q4 sorts by year, then count descending (xdesc first, xasc is stable)
    exps["taxi"] = (
        [f"loadTaxi[{q_str(f'{D}/taxi_10_{E}.csv')}]"],
        [("Q1", "select count i by vendor_name from trips"),
         ("Q2", "select avg total_amount by passenger_count from trips"),
         ("Q3", "select count i by passenger_count, y:pickup_datetime.year from trips"),
         ("Q4", "`y xasc `c xdesc select c:count i by passenger_count, y:pickup_datetime.year, d:floor 0.5+trip_distance from trips")])
    # experiments of the lecture notes with only historical results (scripts/historical); data in HIST_DATA
    H = os.environ.get("HIST_DATA", f"{D}/hist")
    import random
    n = 10 ** E
    keys = random.Random(101).sample(range(n), 100)
    exps["hviews"] = (
        [f"loadViews[{q_str(f'{H}/employee_{E}.csv')};{q_str(f'{H}/techdept.csv')}]"],
        [("View (join)", [f"select dept from techlocation where ssnum={k}" for k in keys]),
         ("Join written in the query", [f"select dept from (select from employee where ssnum={k}) ij techdept" for k in keys]),
         ("Base table", [f"select dept from employee where ssnum={k}" for k in keys])])
    exps["hsuperlin"] = (
        [f"loadSales[{q_str(f'{H}/sales_{E}.csv')};{q_str(f'{H}/item_{E}.csv')};{q_str(f'{H}/customer_{E}.csv')};{q_str(f'{H}/store_{E}.csv')}]"],
        [("Membership tests (in)", "splitIn[]"), ("Outer join (lj)", "splitLj[]")])
    # hsuperlindisk: the same splits, with the two result tables saved to L_DISK_DIR and forced to disk
    dd = os.environ.get("L_DISK_DIR", H)
    exps["hsuperlindisk"] = (exps["hsuperlin"][0],
        [(f"{n} {m}", f"splitDisk[{g};{q_str(dd)};{b}]") for n, g in (("Membership tests (in)", "splitIn"), ("Outer join (lj)", "splitLj"))
         for m, b in (("written to files", "0b"), ("forced to disk", "1b"))]
        + [("Membership tests (in) in memory", "splitIn[]"), ("Outer join (lj) in memory", "splitLj[]")])
    nm = 10 ** 5 if E == 5 else 10 ** 6
    r = random.Random(1001)
    rows = [f"({nm + 10 ** 7 + j}i;{r.randrange(int(0.4 * nm))}i;{r.randrange(1, 10)}i;{r.randrange(max(10, nm // 100))}i;`vendor{r.randrange(20)})" for j in range(1000)]
    exps["hmatview"] = (
        [f"loadMv[{q_str(f'{H}/orders_{E}.csv')};{q_str(f'{H}/mvitem_{E}.csv')}]"],
        [("Query on the join", "vq[]"), ("Query on the materialized view", "0!vo"), ("Rebuild the materialized view", "`vo set vq[]"),
         ("1000 inserts without maintenance", [f"`orders insert {x}" for x in rows]),
         ("1000 inserts with incremental maintenance", [f"insMv[{x}]" for x in rows])])
    qs = []
    for qn, f in (("Q1", "q1[{li}]"), ("6-way join", "sixway[{li};{o};{c}]")):
        for pct, (li, o, c) in ((100, ("lineitem", "orders", "customer")), (10, ("li10", "ord10", "cu10")), (1, ("li1", "ord1", "cu1"))):
            qs.append((f"{qn} {'full data' if pct == 100 else f'{pct}pct sample'}", f.format(li=li, o=o, c=c)))
    exps["happrox"] = ([f"loadApprox[{q_str(tpch)}]"], qs)
    return exps


def main():
    E, D, O = int(sys.argv[1]), os.path.abspath(sys.argv[2]), os.path.abspath(sys.argv[3])
    names = sys.argv[4:] or ["clustered", "scanrange", "multipoint", "retrieve", "denorm",
                             "distinct", "correlated", "vpscan", "vppoint", "loop"]
    os.makedirs(O, exist_ok=True)
    exps = experiments(E, D)
    c = QConn(HOST, PORT)
    c.query(f"\\l {HERE}/load.q")
    for name in names:
        loads, queries = exps[name]
        c.query("delete from `.;.Q.gc[]")  # drop the previous experiment's tables
        c.query(f"\\l {HERE}/load.q")
        for l in loads:
            t0 = time.perf_counter()
            c.query(l)
            print(f"{name}: {l.split('[')[0]} in {time.perf_counter() - t0:.1f} s", flush=True)
        out = f"{O}/l_{name}_10_{E}.csv"
        with open(out, "w") as fh:
            fh.write("dbms,label,iteration,execution_time,response_time\n")
            for label, q in queries:
                block = q if isinstance(q, list) else [q]
                for i in range(1, RUNS + 1):
                    v1 = 800 + i - 1
                    sub = [s.replace("{v1}", str(v1)).replace("{v2}", str(v1 + 1000)) for s in block]
                    server = 0.0
                    lab = label
                    t0 = time.perf_counter()
                    try:
                        for s in sub:
                            c.query(s)
                        resp = time.perf_counter() - t0
                    except RuntimeError as e:
                        # q IPC messages are limited to 2 GB: a larger result cannot be sent to the
                        # client, so only the server-side time is recorded for this query
                        if "limit" not in str(e) or len(sub) != 1:
                            raise
                        resp = None
                        lab = label + " (server time; result over the 2 GB IPC limit)"
                    # server-side time of the same block (q's \t, in ms), measured on a separate run
                    if len(sub) == 1:
                        b = c.query("\\t " + sub[0])
                        n = {0xF9: 8, 0xFA: 4}.get(b[0], 0)  # long or int atom, in ms
                        server = int.from_bytes(b[1:1 + n], "little", signed=True) / 1000.0 if n else float("nan")
                    if resp is None:
                        resp = server
                    fh.write(f"l,{lab},{i},{server:.6f},{resp:.6f}\n")
                fh.flush()
                if len(block) == 1:  # rows returned, to compare with the other systems
                    b = c.query("count " + sub[0])
                    n = {0xF9: 8, 0xFA: 4}.get(b[0], 0)
                    print(f"    {label}: {int.from_bytes(b[1:1 + n], 'little', signed=True) if n else '?'} rows", flush=True)
        means = {}
        for line in open(out).read().splitlines()[1:]:
            _, label, it, _, r = line.split(",")
            if int(it) > 1:
                means.setdefault(label, []).append(float(r))
        for label, v in means.items():
            print(f"    {label:30s} {sum(v) / len(v):.4f} s")


if __name__ == "__main__":
    main()
