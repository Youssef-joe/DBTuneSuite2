#!/usr/bin/env python3
"""Experiments of the lecture notes that had only historical (2001-era) results, on PostgreSQL, MySQL and DuckDB.

Unlike the first paper's shell scripts (one client process per query), this harness keeps one connection
per system (per thread for the concurrent tests), so the times are those of the statements themselves.

Experiments (slides of dbtune2026.pptx in brackets):
  views       [172-173] a selection on a view over a join vs the same selection on the base table
  superlin    [201-206] split sales into successful and unsuccessful: insert/delete, small batches, outer join
  matview     [260-263] vendor totals: query on the join vs a materialized view; rebuild and incremental maintenance
  approx      [266-271] TPC-H Q1 and a 6-way join on lineitem vs 1% and 10% samples (time and error)
  counter     [27-28]   inserts by N threads with a system counter (sequence) vs an ad hoc counter table
  locking     [23-24]   10,000 single-row update / insert transactions with row locking vs table locking
  insertpts   [29-30]   inserts by N threads: sequential key, random key, hashed key (1021 insertion points)
  isolation   [15-17]   a summation query with N threads swapping balances, per isolation level: correct sums and throughput

Usage: hist.py <E> <out_dir> <experiment ...>     E = 5 or 7 (sizes per experiment below)
Systems: SYSTEMS="postgres mysql duckdb" (default). Connections from the environment of
scripts/dbt2/<machine>/env.sh (PGHOST PGPORT PGUSER, MYSQL_SOCKET MYSQL_USER MYSQL_PASSWORD, DUCKDB_DIR);
TPC-H .tbl files from TPCH5 / TPCH7 (directories). Output: <out_dir>/<experiment>_10_E.csv with
dbms,label,iteration,execution_time,response_time (execution_time: not measured, 0) and, for experiments
that also report counts or errors, <out_dir>/<experiment>_10_E_metrics.csv (dbms,label,iteration,metric,value).
"""
import csv, os, random, sys, threading, time

E = int(sys.argv[1])
OUT = sys.argv[2]
EXPS = sys.argv[3:]
SYSTEMS = os.environ.get('SYSTEMS', 'postgres mysql duckdb').split()
RUNS = int(os.environ.get('RUNS', '11'))           # query experiments: 11 runs, the first is dropped
TRUNS = int(os.environ.get('TRUNS', '3'))          # throughput experiments: 3 runs each
DUR = float(os.environ.get('DURATION', '10'))      # isolation: seconds per run
THREADS = [int(x) for x in os.environ.get('THREADS', '1 2 4 8').split()]
DROP_AFTER = os.environ.get('DROP_AFTER', '1') == '1'   # drop each experiment's tables when it is done (disk space)
WORK = os.environ.get('HIST_DATA') or os.path.join(OUT, 'work')   # generated data (HIST_DATA: keep it for L and Caracal)
os.makedirs(WORK, exist_ok=True)
DBNAME = f'hist{E}'


# ------------------------------------------------------------------ connections
class Db:
    """One connection; sql() runs a statement, rows() runs one and fetches every row."""

    def __init__(self, kind, autocommit=True):
        self.kind = kind
        if kind == 'postgres':
            import psycopg2
            self.c = psycopg2.connect(host=os.environ.get('PGHOST', '/var/run/postgresql'), port=os.environ.get('PGPORT', '5432'),
                                      user=os.environ.get('PGUSER', 'root'), dbname=DBNAME)
            self.c.autocommit = autocommit
        elif kind == 'mysql':
            import pymysql
            self.c = pymysql.connect(unix_socket=os.environ.get('MYSQL_SOCKET'), user=os.environ.get('MYSQL_USER', 'root'),
                                     password=os.environ.get('MYSQL_PASSWORD', ''), database=DBNAME, local_infile=True,
                                     autocommit=autocommit)
        else:
            import duckdb
            self.c = duckdb.connect(os.path.join(os.environ['DUCKDB_DIR'], DBNAME + '.duckdb'))
            self.autocommit = autocommit
        self.cur = self.c.cursor()

    def sql(self, q, args=None):
        self.cur.execute(q, args) if args is not None else self.cur.execute(q)

    def rows(self, q, args=None):
        self.sql(q, args)
        return self.cur.fetchall()

    def one(self, q, args=None):
        return self.rows(q, args)[0][0]

    def begin(self):
        if self.kind == 'postgres':
            pass  # psycopg2 with autocommit off opens the transaction on the first statement
        elif self.kind == 'mysql':
            self.sql('START TRANSACTION')
        else:
            self.sql('BEGIN TRANSACTION')

    def commit(self):
        if self.kind == 'duckdb':
            self.sql('COMMIT')
        else:
            self.c.commit()

    def rollback(self):
        try:
            if self.kind == 'duckdb':
                self.sql('ROLLBACK')
            else:
                self.c.rollback()
        except Exception:
            pass

    def close(self):
        self.c.close()

    def p(self):  # parameter marker
        return '?' if self.kind == 'duckdb' else '%s'


def thread_db(kind, base):
    """A connection for a worker thread (DuckDB: a cursor of the same database)."""
    if kind == 'duckdb':
        d = Db.__new__(Db)
        d.kind, d.c, d.autocommit = kind, base.c.cursor(), True
        d.cur = d.c
        return d
    return Db(kind, autocommit=False)


def create_database(kind):
    if kind == 'postgres':
        import psycopg2
        c = psycopg2.connect(host=os.environ.get('PGHOST', '/var/run/postgresql'), port=os.environ.get('PGPORT', '5432'),
                             user=os.environ.get('PGUSER', 'root'), dbname='postgres')
        c.autocommit = True
        cur = c.cursor()
        cur.execute('SELECT 1 FROM pg_database WHERE datname = %s', (DBNAME,))
        if not cur.fetchall():
            cur.execute(f'CREATE DATABASE {DBNAME}')
        c.close()
    elif kind == 'mysql':
        import pymysql
        c = pymysql.connect(unix_socket=os.environ.get('MYSQL_SOCKET'), user=os.environ.get('MYSQL_USER', 'root'),
                            password=os.environ.get('MYSQL_PASSWORD', ''), autocommit=True)
        c.cursor().execute(f'CREATE DATABASE IF NOT EXISTS {DBNAME}')
        c.close()


def load_csv(db, table, path, sep=',', header=False):
    """Bulk-load a CSV file (no quoting) into an existing table."""
    path = os.path.abspath(path)
    if db.kind == 'postgres':
        with open(path) as f:
            db.cur.copy_expert(f"COPY {table} FROM STDIN WITH (FORMAT csv, DELIMITER '{sep}', HEADER {str(header).lower()})", f)
    elif db.kind == 'mysql':
        db.sql(f"LOAD DATA LOCAL INFILE '{path}' INTO TABLE {table} FIELDS TERMINATED BY '{sep}' IGNORE {1 if header else 0} LINES")
    else:
        db.sql(f"COPY {table} FROM '{path}' (DELIMITER '{sep}', HEADER {str(header).lower()})")


def drop(db, *tables):
    for t in tables:
        db.sql(f'DROP TABLE IF EXISTS {t}')


def drop_pg_mv(db):
    k = db.rows("SELECT relkind FROM pg_class WHERE relname = 'vendoroutstanding'")
    if k and k[0][0] == 'm':
        db.sql('DROP MATERIALIZED VIEW vendoroutstanding')


def analyze(db, *tables):
    for t in tables:
        if db.kind == 'postgres':
            db.sql(f'ANALYZE {t}')
        elif db.kind == 'mysql':
            db.rows(f'ANALYZE TABLE {t}')
    if db.kind == 'duckdb':
        db.sql('CHECKPOINT')


# ------------------------------------------------------------------ output
class Out:
    def __init__(self, exp):
        self.path = os.path.join(OUT, f'{exp}_10_{E}.csv')
        self.mpath = os.path.join(OUT, f'{exp}_10_{E}_metrics.csv')
        self.f = open(self.path, 'w', newline='')
        self.w = csv.writer(self.f)
        self.w.writerow(['dbms', 'label', 'iteration', 'execution_time', 'response_time'])
        self.mf = None

    def time(self, dbms, label, it, t):
        self.w.writerow([dbms, label, it, '0', f'{t:.6f}'])
        self.f.flush()

    def metric(self, dbms, label, it, name, value):
        if self.mf is None:
            self.mf = open(self.mpath, 'w', newline='')
            self.mw = csv.writer(self.mf)
            self.mw.writerow(['dbms', 'label', 'iteration', 'metric', 'value'])
        self.mw.writerow([dbms, label, it, name, value])
        self.mf.flush()


def get_out(exp):
    if exp not in OUTS:
        OUTS[exp] = Out(exp)
    return OUTS[exp]


def say(*a):
    print(time.strftime('%H:%M:%S'), *a, flush=True)


def summary(out, dbms, label):
    ts = []
    with open(out.path) as f:
        for r in csv.DictReader(f):
            if r['dbms'] == dbms and r['label'] == label and int(r['iteration']) > 1:
                ts.append(float(r['response_time']))
    if ts:
        say(f'  {dbms:9s} {label:45s} {sum(ts) / len(ts):.4f} s')


def timed_runs(out, db, label, fn, runs=None, before=None):
    """fn() run `runs` times; before() (untimed) runs first each time. Returns fn's last result."""
    r = None
    for i in range(1, (runs or RUNS) + 1):
        if before:
            before()
        t0 = time.perf_counter()
        r = fn(i)
        out.time(db.kind, label, i, time.perf_counter() - t0)
    summary(out, db.kind, label)
    return r


# ------------------------------------------------------------------ data
def gen_file(name, n, row):
    """Write n rows (row(i) -> tuple) to WORK/name once; return the path."""
    path = os.path.join(WORK, name)
    if not os.path.exists(path):
        tmp = path + '.tmp'
        with open(tmp, 'w') as f:
            for i in range(n):
                f.write(','.join(map(str, row(i))) + '\n')
        os.rename(tmp, path)
    return path


# ------------------------------------------------------------------ views [172-173]
def data_views():
    rnd = random.Random(1)
    emp = gen_file(f'employee_{E}.csv', 10 ** E, lambda i: (i, f'name{i}', f'dept{rnd.randrange(1000)}', rnd.randrange(10000, 100000)))
    tech = gen_file('techdept.csv', 100, lambda i: (f'dept{i * 10}', f'manager{i}', f'location{i % 7}'))
    return emp, tech


def view_keys(n, i):
    """the 100 employees queried in run i"""
    return random.Random(100 + i).sample(range(n), 100)


def exp_views(kind):
    """employee(ssnum PK, name, dept, salary) with 10^E rows and techdept(dept PK, manager, location) with 100 of
    the 1000 departments; 100 point queries per run: through the view techlocation (a join) or on employee."""
    n = 10 ** E
    emp, tech = data_views()
    db = Db(kind)
    out = get_out('views')
    say(f'views {kind}: loading {n} employees')
    db.sql('DROP VIEW IF EXISTS techlocation')
    drop(db, 'employee', 'techdept')
    db.sql('CREATE TABLE employee (ssnum INT PRIMARY KEY, name VARCHAR(20), dept VARCHAR(10), salary INT)')
    db.sql('CREATE TABLE techdept (dept VARCHAR(10) PRIMARY KEY, manager VARCHAR(20), location VARCHAR(20))')
    load_csv(db, 'employee', emp)
    load_csv(db, 'techdept', tech)
    db.sql('CREATE VIEW techlocation AS SELECT ssnum, techdept.dept, location FROM employee, techdept WHERE employee.dept = techdept.dept')
    analyze(db, 'employee', 'techdept')
    p = db.p()
    keys = lambda i: view_keys(n, i)
    def batch(q):
        def run(i):
            found = 0
            for k in keys(i):
                found += len(db.rows(q, (k,)))
            return found
        return run
    f1 = timed_runs(out, db, 'View (join)', batch(f'SELECT dept FROM techlocation WHERE ssnum = {p}'))
    f2 = timed_runs(out, db, 'Base table', batch(f'SELECT dept FROM employee WHERE ssnum = {p}'))
    out.metric(kind, 'View (join)', RUNS, 'rows', f1)
    out.metric(kind, 'Base table', RUNS, 'rows', f2)
    if DROP_AFTER:
        db.sql('DROP VIEW techlocation'); drop(db, 'employee', 'techdept')
    db.close()


# ------------------------------------------------------------------ superlinearity [201-206]
def data_superlin():
    n = 10 ** 5 if E == 5 else 10 ** 6
    nc, ni, ns = int(0.4 * n), int(0.04 * n), max(10, n // 1000)
    rnd = random.Random(2)
    def fk(m):  # 3% of the references point past the table
        return rnd.randrange(m, m + m // 10 + 1) if rnd.random() < 0.03 else rnd.randrange(m)
    sales = gen_file(f'sales_{E}.csv', n, lambda i: (i, fk(ni), fk(nc), fk(ns), rnd.randrange(1, 1000), rnd.randrange(1, 10)))
    items = gen_file(f'item_{E}.csv', ni, lambda i: (i,))
    custs = gen_file(f'customer_{E}.csv', nc, lambda i: (i,))
    stores = gen_file(f'store_{E}.csv', ns, lambda i: (i,))
    return sales, items, custs, stores


def exp_superlin(kind):
    """sales with 10^5 (E=5) or 10^6 (E=7) rows; customers 0.4n, items 0.04n, stores 0.001n (the slides' ratios);
    each foreign key misses its table with probability 3%. Indexes: item, customer, store, successfulsales(id)."""
    n = 10 ** 5 if E == 5 else 10 ** 6
    sales, items, custs, stores = data_superlin()
    db = Db(kind)
    out = get_out('superlin')
    say(f'superlin {kind}: loading {n} sales')
    cols = 'id INT, itemid INT, customerid INT, storeid INT, amount INT, quantity INT'
    drop(db, 'sales', 'item', 'customer', 'store', 'successfulsales', 'unsuccessfulsales', 'tempsales')
    for t in ('sales', 'successfulsales', 'unsuccessfulsales', 'tempsales'):
        db.sql(f'CREATE TABLE {t} ({cols})')
    db.sql('CREATE TABLE item (itemid INT)')
    db.sql('CREATE TABLE customer (customerid INT)')
    db.sql('CREATE TABLE store (storeid INT)')
    load_csv(db, 'sales', sales); load_csv(db, 'item', items); load_csv(db, 'customer', custs); load_csv(db, 'store', stores)
    db.sql('CREATE INDEX s1 ON item(itemid)')
    db.sql('CREATE INDEX s2 ON customer(customerid)')
    db.sql('CREATE INDEX s3 ON store(storeid)')
    db.sql('CREATE INDEX succ ON successfulsales(id)')
    analyze(db, 'sales', 'item', 'customer', 'store')
    sel = 'sales.id, sales.itemid, sales.customerid, sales.storeid, sales.amount, sales.quantity'
    def reset():
        for t in ('successfulsales', 'unsuccessfulsales', 'tempsales'):
            db.sql(f'DELETE FROM {t}')
    def insert_delete(i):
        db.sql(f'INSERT INTO successfulsales SELECT {sel} FROM sales, item, customer, store WHERE sales.itemid = item.itemid '
               'AND sales.customerid = customer.customerid AND sales.storeid = store.storeid')
        db.sql('INSERT INTO unsuccessfulsales SELECT * FROM sales')
        db.sql('DELETE FROM unsuccessfulsales WHERE id IN (SELECT id FROM successfulsales)')
    def batches(i):
        db.sql(f'INSERT INTO successfulsales SELECT {sel} FROM sales, item, customer, store WHERE sales.itemid = item.itemid '
               'AND sales.customerid = customer.customerid AND sales.storeid = store.storeid')
        step = n // 5  # the slides' 5 batches of 100,000 out of 500,000
        for lo in range(0, n, step):
            db.sql(f'INSERT INTO tempsales SELECT * FROM sales WHERE id BETWEEN {lo} AND {lo + step - 1}')
            db.sql('DELETE FROM tempsales WHERE id IN (SELECT id FROM successfulsales)')
            db.sql('INSERT INTO unsuccessfulsales SELECT * FROM tempsales')
            db.sql('DELETE FROM tempsales')
    def outer(i):
        db.sql('INSERT INTO successfulsales SELECT sales.id, item.itemid, customer.customerid, store.storeid, sales.amount, sales.quantity '
               'FROM ((sales LEFT OUTER JOIN item ON sales.itemid = item.itemid) LEFT OUTER JOIN customer ON sales.customerid = customer.customerid) '
               'LEFT OUTER JOIN store ON sales.storeid = store.storeid')
        db.sql('INSERT INTO unsuccessfulsales SELECT * FROM successfulsales WHERE itemid IS NULL OR customerid IS NULL OR storeid IS NULL')
        db.sql('DELETE FROM successfulsales WHERE itemid IS NULL OR customerid IS NULL OR storeid IS NULL')
    for label, fn in (('Insert, then delete', insert_delete), ('Small batches', batches), ('Outer join', outer)):
        timed_runs(out, db, label, fn, before=reset)
        out.metric(kind, label, RUNS, 'successful', db.one('SELECT count(*) FROM successfulsales'))
        out.metric(kind, label, RUNS, 'unsuccessful', db.one('SELECT count(*) FROM unsuccessfulsales'))
    reset()
    if DROP_AFTER:
        drop(db, 'sales', 'item', 'customer', 'store', 'successfulsales', 'unsuccessfulsales', 'tempsales')
    db.close()


# ------------------------------------------------------------------ materialized views [260-263]
def data_matview():
    n = 10 ** 5 if E == 5 else 10 ** 6
    ni, ns = int(0.4 * n), max(10, n // 100)
    rnd = random.Random(3)
    orders = gen_file(f'orders_{E}.csv', n, lambda i: (i, rnd.randrange(ni), rnd.randrange(1, 10), rnd.randrange(ns), f'vendor{rnd.randrange(20)}'))
    items = gen_file(f'mvitem_{E}.csv', ni, lambda i: (i, rnd.randrange(100, 100000) / 100))
    return orders, items


def exp_matview(kind):
    """orders with 10^5 (E=5) or 10^6 (E=7) rows, items 0.4n, stores 0.01n, 20 vendors (the slides' ratios).
    Times: vendor totals on the join; on the materialized view; a full rebuild of the view; 1000 single-row
    insert transactions without maintenance and with incremental maintenance (a trigger, PostgreSQL and MySQL)."""
    n = 10 ** 5 if E == 5 else 10 ** 6
    ni, ns = int(0.4 * n), max(10, n // 100)
    orders, items = data_matview()
    db = Db(kind)
    out = get_out('matview')
    say(f'matview {kind}: loading {n} orders')
    if kind == 'postgres':
        drop_pg_mv(db)
    if kind == 'mysql':
        db.sql('DROP TRIGGER IF EXISTS orders_mv')
    drop(db, 'vendoroutstanding', 'orders', 'item')
    db.sql('CREATE TABLE orders (ordernum INT, itemnum INT, quantity INT, storeid INT, vendor VARCHAR(10))')
    db.sql('CREATE TABLE item (itemnum INT, price DECIMAL(10,2))')
    load_csv(db, 'orders', orders); load_csv(db, 'item', items)
    db.sql('CREATE INDEX i_order ON orders(itemnum)')
    db.sql('CREATE INDEX i_item ON item(itemnum)')
    analyze(db, 'orders', 'item')
    q = 'SELECT orders.vendor, sum(orders.quantity * item.price) FROM orders, item WHERE orders.itemnum = item.itemnum GROUP BY orders.vendor'
    if kind == 'postgres':
        db.sql(f'CREATE MATERIALIZED VIEW vendoroutstanding (vendor, amount) AS {q}')
        rebuild = lambda i: db.sql('REFRESH MATERIALIZED VIEW vendoroutstanding')
    else:  # no materialized views: a table rebuilt from the query
        db.sql(f'CREATE TABLE vendoroutstanding (vendor VARCHAR(10) PRIMARY KEY, amount DECIMAL(18,2))')
        db.sql(f'INSERT INTO vendoroutstanding {q}')
        def rebuild(i):
            db.sql('DELETE FROM vendoroutstanding')
            db.sql(f'INSERT INTO vendoroutstanding {q}')
    analyze(db, 'vendoroutstanding')
    timed_runs(out, db, 'Query on the join', lambda i: db.rows(q))
    timed_runs(out, db, 'Query on the materialized view', lambda i: db.rows('SELECT * FROM vendoroutstanding'))
    timed_runs(out, db, 'Rebuild the materialized view', rebuild)
    p = db.p()
    base = [n + 10 ** 7]
    def inserts(i):
        r = random.Random(1000 + i)
        for _ in range(1000):
            base[0] += 1
            db.sql(f'INSERT INTO orders VALUES ({p}, {p}, {p}, {p}, {p})', (base[0], r.randrange(ni), r.randrange(1, 10), r.randrange(ns), f'vendor{r.randrange(20)}'))
    timed_runs(out, db, '1000 inserts, no maintenance', inserts)
    if kind in ('postgres', 'mysql'):
        if kind == 'postgres':  # a plain table kept current by a trigger (PostgreSQL has no incremental refresh)
            db.sql('DROP MATERIALIZED VIEW vendoroutstanding')
            db.sql(f'CREATE TABLE vendoroutstanding (vendor VARCHAR(10) PRIMARY KEY, amount DECIMAL(18,2))')
            db.sql(f'INSERT INTO vendoroutstanding {q}')
            db.sql("""CREATE OR REPLACE FUNCTION orders_mv() RETURNS trigger AS $$ BEGIN
                      UPDATE vendoroutstanding SET amount = amount + NEW.quantity * (SELECT price FROM item WHERE itemnum = NEW.itemnum)
                      WHERE vendor = NEW.vendor; RETURN NEW; END $$ LANGUAGE plpgsql""")
            db.sql('CREATE TRIGGER orders_mv AFTER INSERT ON orders FOR EACH ROW EXECUTE FUNCTION orders_mv()')
        else:  # bring the totals up to date with the inserts above, then keep them current
            rebuild(0)
            db.sql("""CREATE TRIGGER orders_mv AFTER INSERT ON orders FOR EACH ROW
                      UPDATE vendoroutstanding SET amount = amount + NEW.quantity * (SELECT price FROM item WHERE itemnum = NEW.itemnum)
                      WHERE vendor = NEW.vendor""")
        timed_runs(out, db, '1000 inserts, incremental maintenance (trigger)', inserts)
        mv = dict((v, float(a)) for v, a in db.rows('SELECT vendor, amount FROM vendoroutstanding'))
        ex = dict((v, float(a)) for v, a in db.rows(q))
        out.metric(kind, 'incremental maintenance', RUNS, 'max relative error', max(abs(mv[v] - ex[v]) / ex[v] for v in ex))
        if kind == 'mysql':
            db.sql('DROP TRIGGER orders_mv')
    if DROP_AFTER:
        if kind == 'postgres':
            drop_pg_mv(db)
        drop(db, 'vendoroutstanding', 'orders', 'item')
    db.close()


# ------------------------------------------------------------------ approximation [266-271]
TPCH_COLS = {
    'lineitem': 'l_orderkey INT, l_partkey INT, l_suppkey INT, l_linenumber INT, l_quantity DECIMAL(15,2), l_extendedprice DECIMAL(15,2), '
                'l_discount DECIMAL(15,2), l_tax DECIMAL(15,2), l_returnflag CHAR(1), l_linestatus CHAR(1), l_shipdate DATE, l_commitdate DATE, '
                'l_receiptdate DATE, l_shipinstruct CHAR(25), l_shipmode CHAR(10), l_comment VARCHAR(44)',
    'orders': 'o_orderkey INT, o_custkey INT, o_orderstatus CHAR(1), o_totalprice DECIMAL(15,2), o_orderdate DATE, o_orderpriority CHAR(15), '
              'o_clerk CHAR(15), o_shippriority INT, o_comment VARCHAR(79)',
    'customer': 'c_custkey INT, c_name VARCHAR(25), c_address VARCHAR(40), c_nationkey INT, c_phone CHAR(15), c_acctbal DECIMAL(15,2), '
                'c_mktsegment CHAR(10), c_comment VARCHAR(117)',
    'supplier': 's_suppkey INT, s_name CHAR(25), s_address VARCHAR(40), s_nationkey INT, s_phone CHAR(15), s_acctbal DECIMAL(15,2), s_comment VARCHAR(101)',
    'nation': 'n_nationkey INT, n_name CHAR(25), n_regionkey INT, n_comment VARCHAR(152)',
    'region': 'r_regionkey INT, r_name CHAR(25), r_comment VARCHAR(152)',
}
Q1 = ("SELECT l_returnflag, l_linestatus, sum(l_quantity), sum(l_extendedprice), sum(l_extendedprice * (1 - l_discount)), "
      "sum(l_extendedprice * (1 - l_discount) * (1 + l_tax)), avg(l_quantity), avg(l_extendedprice), avg(l_discount), count(*) "
      "FROM {li} WHERE l_shipdate <= DATE '1998-08-03' GROUP BY l_returnflag, l_linestatus ORDER BY l_returnflag, l_linestatus")
Q6WAY = ("SELECT n_name, avg(l_extendedprice * (1 - l_discount)) AS revenue FROM {cu}, {ord}, {li}, supplier, nation, region "
         "WHERE c_custkey = o_custkey AND l_orderkey = o_orderkey AND l_suppkey = s_suppkey AND c_nationkey = s_nationkey "
         "AND s_nationkey = n_nationkey AND n_regionkey = r_regionkey AND r_name = 'AFRICA' "
         "AND o_orderdate >= DATE '1993-01-01' AND o_orderdate < DATE '1994-01-01' GROUP BY n_name ORDER BY revenue DESC")


def tbl_to_csv(src, dst):
    """dbgen .tbl (trailing '|') -> '|' separated without the trailing separator."""
    if not os.path.exists(dst):
        with open(src) as f, open(dst + '.tmp', 'w') as g:
            for line in f:
                g.write(line.rstrip('\n').rstrip('|') + '\n')
        os.rename(dst + '.tmp', dst)
    return dst


def data_approx():
    src = os.environ['TPCH5' if E == 5 else 'TPCH7']
    return {t: tbl_to_csv(os.path.join(src, f'{t}.tbl'), os.path.join(WORK, f'tpch_{t}_{E}.csv')) for t in TPCH_COLS}


def exp_approx(kind):
    """TPC-H at the paper's two lineitem sizes; samples: lineitem rows with l_orderkey % 100 = 0 (1%) or % 10 = 0 (10%),
    propagated to orders and customer as in the slides (supplier, nation, region whole). Sums and counts on a sample
    are scaled by 100 or 10; averages are not. Metrics: the largest relative error of any value of the result."""
    src = os.environ['TPCH5' if E == 5 else 'TPCH7']
    db = Db(kind)
    out = get_out('approx')
    say(f'approx {kind}: loading TPC-H from {src}')
    for t in TPCH_COLS:
        drop(db, t)
        db.sql(f'CREATE TABLE {t} ({TPCH_COLS[t]})')
        load_csv(db, t, data_approx()[t], sep='|')
    for pct, m in ((1, 100), (10, 10)):
        drop(db, f'li{pct}', f'ord{pct}', f'cu{pct}')
        db.sql(f'CREATE TABLE li{pct} AS SELECT * FROM lineitem WHERE l_orderkey % {m} = 0')
        db.sql(f'CREATE TABLE ord{pct} AS SELECT * FROM orders WHERE o_orderkey % {m} = 0')
        db.sql(f'CREATE TABLE cu{pct} AS SELECT * FROM customer WHERE c_custkey IN (SELECT o_custkey FROM ord{pct})')
    for t, c in (('orders', 'o_orderkey'), ('customer', 'c_custkey'), ('supplier', 's_suppkey'), ('nation', 'n_nationkey'), ('region', 'r_regionkey'),
                 ('ord1', 'o_orderkey'), ('ord10', 'o_orderkey'), ('cu1', 'c_custkey'), ('cu10', 'c_custkey')):
        db.sql(f'CREATE INDEX {t}_k ON {t}({c})')
    analyze(db, *TPCH_COLS, 'li1', 'ord1', 'cu1', 'li10', 'ord10', 'cu10')
    exact = {}
    for qn, q in (('Q1', Q1), ('6-way join', Q6WAY)):
        for pct in (100, 10, 1):
            if pct == 100:
                sql, scale = q.format(li='lineitem', ord='orders', cu='customer'), 1
            else:
                sql, scale = q.format(li=f'li{pct}', ord=f'ord{pct}', cu=f'cu{pct}'), 100 // pct
            label = f'{qn}, {"full data" if pct == 100 else f"{pct}% sample"}'
            res = timed_runs(out, db, label, lambda i: db.rows(sql))
            vals = {}
            for r in res:
                key = tuple(str(x).strip() for x in r[:2]) if qn == 'Q1' else (str(r[0]).strip(),)
                nums = [float(x) for x in r[2:]] if qn == 'Q1' else [float(r[1])]
                if qn == 'Q1':  # sums (4) and count are scaled; averages (3) are not
                    nums = [x * scale for x in nums[:4]] + nums[4:7] + [nums[7] * scale]
                vals[key] = nums
            if pct == 100:
                exact[qn] = vals
            else:
                ex = exact[qn]
                err = max([(abs(a - b) / abs(b) if b else 0) for k in ex if k in vals for a, b in zip(vals[k], ex[k])], default=float('nan'))
                out.metric(kind, label, RUNS, 'max relative error', f'{err:.4f}')
                out.metric(kind, label, RUNS, 'groups missing', sum(1 for k in ex if k not in vals))
    if DROP_AFTER:
        drop(db, *TPCH_COLS, 'li1', 'ord1', 'cu1', 'li10', 'ord10', 'cu10')
    db.close()


# ------------------------------------------------------------------ counters [27-28]
def run_threads(nthreads, work):
    """work(tid) in nthreads threads; returns (elapsed seconds, list of results)."""
    res = [None] * nthreads
    def go(t):
        res[t] = work(t)
    ts = [threading.Thread(target=go, args=(t,)) for t in range(nthreads)]
    t0 = time.perf_counter()
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    return time.perf_counter() - t0, res


def retrying(db, body):
    """Run body() in a transaction until it commits; returns the number of retries."""
    tries = 0
    while True:
        try:
            db.begin()
            body()
            db.commit()
            return tries
        except Exception as e:
            db.rollback()
            tries += 1
            if tries > 1000:
                raise RuntimeError(f'gave up after 1000 retries: {e}')


def exp_counter(kind):
    """10,000 insert transactions spread over N threads: the key comes from the system (a sequence; MySQL
    AUTO_INCREMENT) or from an ad hoc counter table read and incremented in the inserting transaction."""
    total = int(os.environ.get('COUNTER_INSERTS', '10000'))
    base = Db(kind)
    out = get_out('counter')
    for mode in ('System counter', 'Ad hoc counter table'):
        for nt in THREADS:
            label = f'{mode}, {nt} threads'
            for it in range(1, TRUNS + 1):
                drop(base, 'accounts', 'counter')
                if kind == 'postgres':
                    base.sql('DROP SEQUENCE IF EXISTS seq')
                if kind == 'duckdb':
                    base.sql('DROP SEQUENCE IF EXISTS seq')
                if mode == 'System counter' and kind == 'mysql':
                    base.sql('CREATE TABLE accounts (id INT AUTO_INCREMENT PRIMARY KEY, branch INT, balance INT)')
                else:
                    base.sql('CREATE TABLE accounts (id INT, branch INT, balance INT)')
                if mode == 'System counter' and kind != 'mysql':
                    base.sql('CREATE SEQUENCE seq')
                base.sql('CREATE TABLE counter (nextkey INT)')
                base.sql('INSERT INTO counter VALUES (1)')
                dbs = [thread_db(kind, base) for _ in range(nt)]
                def work(t):
                    db = dbs[t]
                    p = db.p()
                    retries = 0
                    for j in range(t, total, nt):
                        if mode == 'System counter':
                            if kind == 'mysql':
                                body = lambda: db.sql(f'INSERT INTO accounts (branch, balance) VALUES ({p}, {p})', (j % 100, 2789))
                            else:
                                body = lambda: db.sql(f"INSERT INTO accounts VALUES (nextval('seq'), {p}, {p})", (j % 100, 2789))
                        else:
                            def body():
                                lock = '' if kind == 'duckdb' else ' FOR UPDATE'
                                k = db.one(f'SELECT nextkey FROM counter{lock}')
                                db.sql(f'UPDATE counter SET nextkey = {p}', (k + 1,))
                                db.sql(f'INSERT INTO accounts VALUES ({p}, {p}, {p})', (k, j % 100, 2789))
                        retries += retrying(db, body)
                    return retries
                el, res = run_threads(nt, work)
                for d in dbs:
                    if kind != 'duckdb':
                        d.close()
                out.time(kind, label, it, el)
                out.metric(kind, label, it, 'throughput (tx/s)', f'{total / el:.1f}')
                out.metric(kind, label, it, 'retries', sum(res))
                out.metric(kind, label, it, 'distinct keys', base.one('SELECT count(DISTINCT id) FROM accounts'))
            say(f'  {kind:9s} {label:45s} {total / el:.0f} tx/s, retries {sum(res)}')
    base.close()


# ------------------------------------------------------------------ locking overhead [23-24]
def exp_locking(kind):
    """accounts with 10^5 rows; 10,000 single-row update transactions and 10,000 single-row insert transactions,
    one client, with the system's row locking or with the table locked in each transaction (PostgreSQL LOCK TABLE,
    MySQL LOCK TABLES; DuckDB has no lock choice: optimistic concurrency only)."""
    if kind == 'duckdb':
        return
    n, ops = 10 ** 5, 10000
    acc = gen_file('accounts.csv', n, lambda i: (i, i % 100, 1000))
    db = Db(kind, autocommit=False)
    out = get_out('locking')
    p = db.p()
    for lock in ('Row locking', 'Table locking'):
        for op in ('Update', 'Insert'):
            label = f'{op}, {lock.lower()}'
            for it in range(1, TRUNS + 1):
                drop(db, 'accounts'); db.commit()
                db.sql('CREATE TABLE accounts (number INT PRIMARY KEY, branchnum INT, balance DECIMAL(10,2))')
                load_csv(db, 'accounts', acc); db.commit()
                r = random.Random(it)
                t0 = time.perf_counter()
                for j in range(ops):
                    if kind == 'mysql' and lock == 'Table locking':
                        db.sql('SET autocommit = 0')
                        db.sql('LOCK TABLES accounts WRITE')
                    elif kind == 'postgres' and lock == 'Table locking':
                        db.sql('LOCK TABLE accounts IN EXCLUSIVE MODE')
                    if op == 'Update':
                        db.sql(f'UPDATE accounts SET balance = {p} WHERE number = {p}', (r.randrange(100000) / 100, r.randrange(n)))
                    else:
                        db.sql(f'INSERT INTO accounts VALUES ({p}, {p}, {p})', (n + j, j % 100, 2296.12))
                    db.commit()
                    if kind == 'mysql' and lock == 'Table locking':
                        db.sql('UNLOCK TABLES')
                el = time.perf_counter() - t0
                out.time(kind, label, it, el)
                out.metric(kind, label, it, 'throughput (tx/s)', f'{ops / el:.1f}')
            say(f'  {kind:9s} {label:45s} {ops / el:.0f} tx/s')
    db.close()


# ------------------------------------------------------------------ insertion points [29-30]
def exp_insertpts(kind):
    """Inserts by N threads into accounts with a clustered index (MySQL: the primary key; PostgreSQL: a B-tree on
    a heap; DuckDB: an ART primary key): keys in order (one insertion point), random keys, or a hashed attribute
    first (1021 insertion points). One row per transaction."""
    total = int(os.environ.get('INSERTPTS_INSERTS', '20000'))
    base = Db(kind)
    out = get_out('insertpts')
    perm = list(range(total)); random.Random(5).shuffle(perm)
    for mode in ('Sequential key', 'Random key', 'Hashed key (1021 values)'):
        for nt in THREADS:
            label = f'{mode}, {nt} threads'
            for it in range(1, TRUNS + 1):
                drop(base, 'accounts')
                if mode.startswith('Hashed'):
                    base.sql('CREATE TABLE accounts (att INT, ssnum INT, balance INT, PRIMARY KEY (att, ssnum))')
                else:
                    base.sql('CREATE TABLE accounts (att INT, ssnum INT PRIMARY KEY, balance INT)')
                dbs = [thread_db(kind, base) for _ in range(nt)]
                counter = iter(range(total))
                lock = threading.Lock()
                def work(t):
                    db = dbs[t]
                    p = db.p()
                    retries = 0
                    while True:
                        with lock:  # threads take the next key in turn, so the sequential keys arrive in order
                            j = next(counter, None)
                        if j is None:
                            return retries
                        k = j if mode == 'Sequential key' else perm[j]
                        retries += retrying(db, lambda: db.sql(f'INSERT INTO accounts VALUES ({p}, {p}, {p})', (k % 1021, k, 1000)))
                el, res = run_threads(nt, work)
                for d in dbs:
                    if kind != 'duckdb':
                        d.close()
                out.time(kind, label, it, el)
                out.metric(kind, label, it, 'throughput (tx/s)', f'{total / el:.1f}')
                out.metric(kind, label, it, 'retries', sum(res))
            say(f'  {kind:9s} {label:45s} {total / el:.0f} tx/s, retries {sum(res)}')
    base.close()


# ------------------------------------------------------------------ isolation [15-17]
def exp_isolation(kind):
    """accounts with 10^5 rows (total balance fixed). For DURATION seconds: one thread sums all balances in a loop,
    N threads swap the balances of two random accounts (updating the lower number first). Reported: the share of
    sums that are correct and the swap throughput, per isolation level."""
    n = 10 ** 5
    acc = gen_file('accounts.csv', n, lambda i: (i, i % 100, 1000))
    base = Db(kind)
    out = get_out('isolation')
    levels = {'postgres': ['READ COMMITTED', 'REPEATABLE READ', 'SERIALIZABLE'],
              'mysql': ['READ COMMITTED', 'REPEATABLE READ', 'SERIALIZABLE'],
              'duckdb': ['SNAPSHOT']}[kind]
    drop(base, 'accounts')
    base.sql('CREATE TABLE accounts (number INT PRIMARY KEY, branchnum INT, balance INT)')
    load_csv(base, 'accounts', acc)
    # balances differ, so a swap changes a partial sum: set balance = number + 1
    base.sql('UPDATE accounts SET balance = number + 1')
    total = base.one('SELECT sum(balance) FROM accounts')
    for lev in levels:
        for nt in THREADS:
            label = f'{lev.title()}, {nt} swap threads'
            for it in range(1, TRUNS + 1):
                dbs = [thread_db(kind, base) for _ in range(nt + 1)]
                for d in dbs:
                    if kind == 'postgres':
                        d.c.set_session(isolation_level=lev, autocommit=False)
                    elif kind == 'mysql':
                        d.sql(f'SET SESSION TRANSACTION ISOLATION LEVEL {lev}')
                stop = [False]
                def work(t):
                    db = dbs[t]
                    p = db.p()
                    if t == 0:  # the summation query
                        good = bad = 0
                        while not stop[0]:
                            try:
                                db.begin()
                                s = db.one('SELECT sum(balance) FROM accounts')
                                db.commit()
                            except Exception:
                                db.rollback()
                                continue
                            if int(s) == total:
                                good += 1
                            else:
                                bad += 1
                        return (good, bad)
                    r = random.Random(it * 100 + t)
                    done = fails = 0
                    while not stop[0]:
                        x, y = sorted(r.sample(range(n), 2))
                        try:
                            db.begin()
                            vx = db.one(f'SELECT balance FROM accounts WHERE number = {p}', (x,))
                            vy = db.one(f'SELECT balance FROM accounts WHERE number = {p}', (y,))
                            db.sql(f'UPDATE accounts SET balance = {p} WHERE number = {p}', (vy, x))
                            db.sql(f'UPDATE accounts SET balance = {p} WHERE number = {p}', (vx, y))
                            db.commit()
                            done += 1
                        except Exception:
                            db.rollback()
                            fails += 1
                    return (done, fails)
                timer = threading.Timer(DUR, lambda: stop.__setitem__(0, True))
                timer.start()
                el, res = run_threads(nt + 1, work)
                good, bad = res[0]
                swaps = sum(r[0] for r in res[1:]); aborts = sum(r[1] for r in res[1:])
                for d in dbs:
                    if kind != 'duckdb':
                        d.close()
                out.time(kind, label, it, el)
                out.metric(kind, label, it, 'correct sums', good)
                out.metric(kind, label, it, 'wrong sums', bad)
                out.metric(kind, label, it, 'swaps/s', f'{swaps / el:.1f}')
                out.metric(kind, label, it, 'aborted swaps', aborts)
                # serializable swaps keep the total; at weaker levels concurrent swaps of a shared
                # account can lose an update (the read-then-write anomaly). Record it, then reset.
                drift = int(base.one('SELECT sum(balance) FROM accounts')) - int(total)
                out.metric(kind, label, it, 'total drift', drift)
                if drift:
                    base.sql('UPDATE accounts SET balance = number + 1')
            say(f'  {kind:9s} {label:45s} correct {good}/{good + bad} sums, {swaps / el:.0f} swaps/s, {aborts} aborts, drift {drift}')
    base.close()


OUTS = {}
FUNCS = {'views': exp_views, 'superlin': exp_superlin, 'matview': exp_matview, 'approx': exp_approx,
         'counter': exp_counter, 'locking': exp_locking, 'insertpts': exp_insertpts, 'isolation': exp_isolation}

if __name__ == '__main__':
    if EXPS == ['gen']:  # only write the data files (for L and Caracal), into HIST_DATA
        for f in (data_views, data_superlin, data_matview, data_approx):
            f()
        say(f'data in {WORK}')
        sys.exit(0)
    for kind in SYSTEMS:
        create_database(kind)
    for x in EXPS:
        for kind in SYSTEMS:
            say(f'=== {x} on {kind} (10^{E})')
            try:
                FUNCS[x](kind)
            except Exception as e:
                say(f'FAILED {x} on {kind}: {type(e).__name__}: {e}')
    say('done')
