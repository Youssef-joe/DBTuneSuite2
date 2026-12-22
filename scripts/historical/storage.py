#!/usr/bin/env python3
"""Lecture-notes experiments on logging, checkpoints, the buffer, prefetching and page usage (slides marked
"(historical)": 43, 47, 51, 54, 55), on PostgreSQL, MySQL and DuckDB, on a machine where we control the servers.

Unlike hist.py, these experiments change server settings that need a restart and measure cold reads, so they run
their own PostgreSQL instance (initdb in $PGX, port $PGXPORT, owned by the user: no root needed to restart it or to
drop its files from the OS cache) and restart the user-level MySQL with extra options. Cold reads: PostgreSQL and
DuckDB files are dropped from the OS page cache with posix_fadvise(DONTNEED) after a sync; MySQL uses O_DIRECT, so
a restart (with the buffer pool dump/load at startup off) empties its cache.

Experiments (slides of dbtune2026.pptx in brackets):
  groupcommit [43] single-row insert transactions by 1, 4, 16 threads; PostgreSQL commit_delay 0/100/1000 us and
                   synchronous_commit off; MySQL binlog_group_commit_sync_delay 0/100/1000 us and
                   innodb_flush_log_at_trx_commit 2; DuckDB as is
  checkpoint  [47] 4 threads of single-row updates on 10^6 accounts for DURATION s; frequent vs rare checkpoints
                   (PostgreSQL max_wal_size / checkpoint_timeout, MySQL innodb_redo_log_capacity, DuckDB
                   checkpoint_threshold)
  bufsize     [49-51] employees (10^7 rows, clustered on lat, 10 values of lat) with a warm buffer of 64 MB .. 2 GB:
                   scan (sum(long)) and multipoint (lat = ?) query throughput
  prefetch    [52-54] cold scan of lineitem: MySQL innodb_read_ahead_threshold; PostgreSQL effective_io_concurrency
                   on a bitmap heap scan (PostgreSQL 16 prefetches only there)
  fillfactor  [55] lineitem (1.2 * 10^6 rows) stored with page usage 25..100%; cold and warm scan

Usage: storage.py 7 <out_dir> <experiment ...>   (environment of scripts/dbt2/<machine>/env.sh plus PGX, PGXPORT)
Output: <out_dir>/<experiment>_10_7.csv and _metrics.csv as in hist.py.
"""
import os, subprocess, sys, threading, time, glob

HOME = os.path.expanduser('~')
PGX = os.environ.get('PGX', f'{HOME}/dbt/pgx')
PGXPORT = os.environ.get('PGXPORT', '5433')
PGBIN = os.environ.get('PGBIN', '/usr/lib/postgresql/16/bin')
os.environ['PGHOST'] = PGX + '_sock'
os.environ['PGPORT'] = PGXPORT
import hist  # noqa: E402  (reads E, OUT, EXPS from sys.argv like this script)
from hist import Db, thread_db, create_database, load_csv, drop, analyze, get_out, say, run_threads, retrying, gen_file

TRUNS = hist.TRUNS
DUR = float(os.environ.get('DURATION', '30'))
MYSQL_DIR = f'{HOME}/dbt/mysql'
MYSQL_B = f'{HOME}/dbt/mysql-9.7.4/bin'
TPCH = os.environ.get('TPCH7', f'{HOME}/dbt/mdata7/tpch_big')


# ------------------------------------------------------------------ servers
def sh(cmd, check=True):
    return subprocess.run(cmd, shell=True, check=check, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True).stdout


def pg_stop():
    sh(f'{PGBIN}/pg_ctl -D {PGX} stop -m fast -w', check=False)


def pg_start(**settings):
    """(Re)start the private PostgreSQL with these settings on top of its defaults."""
    if not os.path.exists(f'{PGX}/PG_VERSION'):
        sh(f'{PGBIN}/initdb -D {PGX} -A trust -U {os.environ.get("USER")} > /dev/null')
    os.makedirs(PGX + '_sock', exist_ok=True)
    pg_stop()
    opts = {'port': PGXPORT, 'unix_socket_directories': PGX + '_sock', 'listen_addresses': "''", **settings}
    o = ' '.join(f'-c {k}={v}' for k, v in opts.items())
    sh(f'{PGBIN}/pg_ctl -D {PGX} -l {PGX}.log -o "{o}" start -w')
    create_database('postgres')


def my_stop():
    sh(f'LD_LIBRARY_PATH={HOME}/dbt/lib {MYSQL_B}/mysqladmin --defaults-file={MYSQL_DIR}/my.cnf shutdown', check=False)
    for _ in range(300):
        if not sh('pgrep -x mysqld', check=False).strip():
            return
        time.sleep(1)


def my_start(**settings):
    """(Re)start MySQL with these options; the buffer pool starts empty (no dump/load)."""
    my_stop()
    opts = {'innodb_buffer_pool_load_at_startup': 'OFF', 'innodb_buffer_pool_dump_at_shutdown': 'OFF', **settings}
    o = ' '.join(f'--{k}={v}' for k, v in opts.items())
    sh(f'rm -f {MYSQL_DIR}/mysql.sock {MYSQL_DIR}/mysql.sock.lock; LD_LIBRARY_PATH={HOME}/dbt/lib nohup {MYSQL_B}/mysqld '
       f'--defaults-file={MYSQL_DIR}/my.cnf {o} > /dev/null 2>&1 &')
    for _ in range(300):
        if 'alive' in sh(f'{MYSQL_B}/mysqladmin --defaults-file={MYSQL_DIR}/my.cnf ping 2>&1', check=False):
            break
        time.sleep(1)
    create_database('mysql')


def start(kind, **settings):
    if kind == 'postgres':
        pg_start(**settings)
    elif kind == 'mysql':
        my_start(**settings)


def evict(paths):
    """Drop files from the OS page cache (after writing back dirty pages)."""
    os.sync()
    n = 0
    for p in paths:
        for f in (glob.glob(os.path.join(p, '**'), recursive=True) if os.path.isdir(p) else [p]):
            if os.path.isfile(f):
                try:
                    fd = os.open(f, os.O_RDONLY)
                    os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED)
                    os.close(fd)
                    n += 1
                except OSError:
                    pass
    return n


def duck_path():
    return os.path.join(os.environ['DUCKDB_DIR'], hist.DBNAME + '.duckdb')


def cold(kind, db, **settings):
    """Empty the system's cache and the OS cache of its files; returns a new connection."""
    if db:
        db.close()
    if kind == 'postgres':
        pg_stop(); evict([PGX]); pg_start(**settings)
    elif kind == 'mysql':
        my_stop(); my_start(**settings)
    else:
        evict([duck_path(), duck_path() + '.wal'])
    d = Db(kind)
    if kind == 'duckdb' and settings.get('memory_limit'):
        d.sql(f"SET memory_limit = '{settings['memory_limit']}'")
    return d


def timed(out, kind, label, it, fn):
    t0 = time.perf_counter()
    r = fn()
    el = time.perf_counter() - t0
    out.time(kind, label, it, el)
    return el, r


# ------------------------------------------------------------------ group commit [43]
def exp_groupcommit(kind):
    total = int(os.environ.get('GC_INSERTS', '6000'))
    out = get_out('groupcommit')
    configs = {'postgres': [('commit_delay 0', {}),
                            ('commit_delay 100 us', {'commit_delay': 100, 'commit_siblings': 1}),
                            ('commit_delay 1000 us', {'commit_delay': 1000, 'commit_siblings': 1}),
                            ('synchronous_commit off', {'synchronous_commit': 'off'})],
               'mysql': [('group commit delay 0', {}),
                         ('group commit delay 100 us', {'binlog_group_commit_sync_delay': 100}),
                         ('group commit delay 1000 us', {'binlog_group_commit_sync_delay': 1000}),
                         ('flush log at commit off (2)', {'innodb_flush_log_at_trx_commit': 2, 'sync_binlog': 0})],
               'duckdb': [('default', {})]}[kind]
    for name, st in configs:
        start(kind, **st)
        base = Db(kind)
        for nt in (1, 4, 16):
            label = f'{name}, {nt} thread{"s" if nt > 1 else ""}'
            for it in range(1, TRUNS + 1):
                drop(base, 'gc')
                base.sql('CREATE TABLE gc (id INT, a INT, b INT, pad VARCHAR(100))')
                dbs = [thread_db(kind, base) for _ in range(nt)]
                def work(t):
                    db = dbs[t]; p = db.p(); retries = 0
                    for j in range(t, total, nt):
                        retries += retrying(db, lambda: db.sql(f'INSERT INTO gc VALUES ({p}, {p}, {p}, {p})', (j, j % 97, j % 89, 'x' * 90)))
                    return retries
                el, res = run_threads(nt, work)
                for d in dbs:
                    if kind != 'duckdb':
                        d.close()
                out.time(kind, label, it, el)
                out.metric(kind, label, it, 'throughput (tx/s)', f'{total / el:.1f}')
                out.metric(kind, label, it, 'rows', base.one('SELECT count(*) FROM gc'))
            say(f'  {kind:9s} {label:45s} {total / el:.0f} tx/s')
        drop(base, 'gc')
        base.close()


# ------------------------------------------------------------------ checkpoints [47]
def exp_checkpoint(kind):
    n = 10 ** 6
    acc = gen_file('ckpt_accounts.csv', n, lambda i: (i, i % 100, 1000, 'p' * 100))
    out = get_out('checkpoint')
    configs = {'postgres': [('frequent checkpoints (max_wal_size 32MB, timeout 30s)', {'max_wal_size': '32MB', 'min_wal_size': '32MB', 'checkpoint_timeout': '30s'}),
                            ('rare checkpoints (max_wal_size 8GB, timeout 1h)', {'max_wal_size': '8GB', 'checkpoint_timeout': '1h'})],
               'mysql': [('small redo log (8MB)', {'innodb_redo_log_capacity': '8M'}),
                         ('large redo log (1GB)', {'innodb_redo_log_capacity': '1G'})],
               'duckdb': [('checkpoint threshold 1MB', {'checkpoint_threshold': '1MB'}),
                          ('checkpoint threshold 1GB', {'checkpoint_threshold': '1GB'})]}[kind]
    nt = 4
    for name, st in configs:
        start(kind, **({} if kind == 'duckdb' else st))
        base = Db(kind)
        if kind == 'duckdb':
            base.sql(f"SET checkpoint_threshold = '{st['checkpoint_threshold']}'")
        drop(base, 'accounts')
        base.sql('CREATE TABLE accounts (id INT PRIMARY KEY, branch INT, balance INT, pad VARCHAR(100))')
        load_csv(base, 'accounts', acc)
        analyze(base, 'accounts')
        if kind == 'postgres':
            base.sql('CHECKPOINT')
        for it in range(1, TRUNS + 1):
            ck0 = base.one('SELECT checkpoints_timed + checkpoints_req FROM pg_stat_bgwriter') if kind == 'postgres' else 0
            dbs = [thread_db(kind, base) for _ in range(nt)]
            stop = [False]
            def work(t):
                db = dbs[t]; p = db.p(); r = __import__('random').Random(it * 10 + t); done = 0
                while not stop[0]:
                    k = r.randrange(n)
                    retrying(db, lambda: db.sql(f'UPDATE accounts SET balance = balance + 1 WHERE id = {p}', (k,)))
                    done += 1
                return done
            timer = threading.Timer(DUR, lambda: stop.__setitem__(0, True)); timer.start()
            el, res = run_threads(nt, work)
            for d in dbs:
                if kind != 'duckdb':
                    d.close()
            out.time(kind, name, it, el)
            out.metric(kind, name, it, 'throughput (tx/s)', f'{sum(res) / el:.1f}')
            if kind == 'postgres':
                out.metric(kind, name, it, 'checkpoints', base.one('SELECT checkpoints_timed + checkpoints_req FROM pg_stat_bgwriter') - ck0)
            say(f'  {kind:9s} {name:55s} {sum(res) / el:.0f} tx/s')
        drop(base, 'accounts')
        base.close()


# ------------------------------------------------------------------ buffer size [49-51]
def exp_bufsize(kind):
    n = int(os.environ.get('BUF_ROWS', 10 ** 7))
    rnd = __import__('random').Random(5)
    emp = gen_file(f'buf_employees_{n}.csv', n, lambda i: (i, f'name{i}', rnd.randrange(10), rnd.randrange(10), rnd.randrange(100), rnd.randrange(100)))
    out = get_out('bufsize')
    sizes = os.environ.get('BUF_SIZES', '64MB 128MB 256MB 512MB 1GB 2GB').split()
    start(kind)
    db = Db(kind)
    say(f'bufsize {kind}: loading {n} employees')
    drop(db, 'employees')
    if kind == 'mysql':  # clustered on lat: the primary key
        db.sql('CREATE TABLE employees (ssnum INT, name VARCHAR(20), lat INT, `long` INT, hundreds1 INT, hundreds2 INT, PRIMARY KEY (lat, ssnum))')
        load_csv(db, 'employees', emp)
    elif kind == 'postgres':
        db.sql('CREATE TABLE employees (ssnum INT, name VARCHAR(20), lat INT, long INT, hundreds1 INT, hundreds2 INT)')
        load_csv(db, 'employees', emp)
        db.sql('CREATE INDEX c ON employees (lat)'); db.sql('CLUSTER employees USING c')
    else:
        db.sql('CREATE TABLE e0 (ssnum INT, name VARCHAR(20), lat INT, long INT, hundreds1 INT, hundreds2 INT)')
        load_csv(db, 'e0', emp)
        db.sql('CREATE TABLE employees AS SELECT * FROM e0 ORDER BY lat'); drop(db, 'e0')
    analyze(db, 'employees')
    lng = '`long`' if kind == 'mysql' else 'long'
    if kind == 'postgres':
        out.metric(kind, 'table size', 1, 'MB', db.one("SELECT pg_total_relation_size('employees') / 1048576"))
    elif kind == 'mysql':
        out.metric(kind, 'table size', 1, 'MB', db.one("SELECT (data_length + index_length) / 1048576 FROM information_schema.tables WHERE table_name = 'employees'"))
    db.close()
    for sz in sizes:
        st = {'postgres': {'shared_buffers': sz}, 'mysql': {'innodb_buffer_pool_size': sz.replace('MB', 'M').replace('GB', 'G')},
              'duckdb': {'memory_limit': sz}}[kind]
        start(kind, **({} if kind == 'duckdb' else st))
        db = Db(kind)
        if kind == 'duckdb':
            db.sql(f"SET memory_limit = '{sz}'")
        for qn, q in (('Scan query', f'SELECT sum({lng}) FROM employees'),
                      ('Multipoint query', f'SELECT max(name), sum(hundreds1) FROM employees WHERE lat = {{}}')):
            db.rows(q.format(0))  # warm the buffer
            reps = 5
            for it in range(1, TRUNS + 1):
                el, _ = timed(out, kind, f'{qn}, buffer {sz}', it, lambda: [db.rows(q.format((it * reps + j) % 10)) for j in range(reps)])
                out.metric(kind, f'{qn}, buffer {sz}', it, 'queries/s', f'{reps / el:.2f}')
            say(f'  {kind:9s} {qn + ", buffer " + sz:40s} {reps / el:.2f} q/s')
        db.close()
    db = Db(kind); drop(db, 'employees'); db.close()


# ------------------------------------------------------------------ prefetching [52-54]
LI_COLS = ('l_orderkey INT, l_partkey INT, l_suppkey INT, l_linenumber INT, l_quantity DECIMAL(15,2), l_extendedprice DECIMAL(15,2), '
           'l_discount DECIMAL(15,2), l_tax DECIMAL(15,2), l_returnflag CHAR(1), l_linestatus CHAR(1), l_shipdate DATE, '
           'l_commitdate DATE, l_receiptdate DATE, l_shipinstruct CHAR(25), l_shipmode CHAR(10), l_comment VARCHAR(44)')


def lineitem_csv(rows=None):
    """lineitem.tbl without the trailing '|', the first `rows` lines (all if None)"""
    name = f'li_{rows or "all"}.csv'
    path = os.path.join(hist.WORK, name)
    if not os.path.exists(path):
        with open(os.path.join(TPCH, 'lineitem.tbl')) as f, open(path + '.tmp', 'w') as g:
            for i, line in enumerate(f):
                if rows and i >= rows:
                    break
                g.write(line.rstrip('\n').rstrip('|') + '\n')
        os.rename(path + '.tmp', path)
    return path


def exp_prefetch(kind):
    if kind == 'duckdb':
        return
    out = get_out('prefetch')
    li = lineitem_csv(int(os.environ['LI_ROWS']) if os.environ.get('LI_ROWS') else None)
    start(kind)
    db = Db(kind)
    say(f'prefetch {kind}: loading lineitem')
    drop(db, 'lineitem')
    pk = ', PRIMARY KEY (l_orderkey, l_linenumber)' if kind == 'mysql' else ''
    db.sql(f'CREATE TABLE lineitem ({LI_COLS}{pk})')
    load_csv(db, 'lineitem', li, sep='|')
    if kind == 'postgres':
        db.sql('CREATE INDEX li_part ON lineitem (l_partkey)')
    analyze(db, 'lineitem')
    if kind == 'mysql':
        settings = [(f'read-ahead threshold {v}', {'innodb_read_ahead_threshold': v}) for v in (0, 16, 32, 56, 64)]
        settings.append(('random read-ahead on', {'innodb_random_read_ahead': 'ON'}))
        q = 'SELECT avg(l_discount) FROM lineitem'
    else:  # a bitmap heap scan over 2% of the parts: the only scan PostgreSQL 16 prefetches for
        settings = [(f'effective_io_concurrency {v}', {'effective_io_concurrency': v}) for v in (0, 1, 8, 32, 128)]
        q = ('SELECT /* bitmap */ avg(l_discount) FROM lineitem WHERE l_partkey < 4000')
    for name, st in settings:
        for it in range(1, TRUNS + 1):
            db = cold(kind, db, **st)
            if kind == 'postgres':
                db.sql('SET enable_seqscan = off; SET enable_indexscan = off')
            el, _ = timed(out, kind, name, it, lambda: db.rows(q))
        say(f'  {kind:9s} {name:40s} {el:.2f} s (cold)')
    drop(db, 'lineitem'); db.close()


# ------------------------------------------------------------------ usage factor [55]
def exp_fillfactor(kind):
    if kind == 'duckdb':
        return
    out = get_out('fillfactor')
    li = lineitem_csv(int(os.environ.get('FF_ROWS', 1200000)))
    for ff in (100, 75, 50, 25):
        start(kind, **({'innodb_fill_factor': ff} if kind == 'mysql' else {}))
        db = Db(kind)
        drop(db, 'lineitem')
        if kind == 'postgres':
            db.sql(f'CREATE TABLE lineitem ({LI_COLS}) WITH (fillfactor = {ff})')
            load_csv(db, 'lineitem', li, sep='|')
            size = db.one("SELECT pg_relation_size('lineitem') / 1048576")
        else:  # the fill factor applies when the clustered index is built sorted: load, then rebuild
            db.sql(f'CREATE TABLE lineitem ({LI_COLS}, PRIMARY KEY (l_orderkey, l_linenumber))')
            load_csv(db, 'lineitem', li, sep='|')
            db.sql('ALTER TABLE lineitem ENGINE = InnoDB')
            analyze(db, 'lineitem')
            size = db.one("SELECT data_length / 1048576 FROM information_schema.tables WHERE table_name = 'lineitem'")
        analyze(db, 'lineitem')
        label = f'usage factor {ff}%'
        out.metric(kind, label, 1, 'table MB', size)
        q = 'SELECT avg(l_discount) FROM lineitem'
        for it in range(1, TRUNS + 1):
            db = cold(kind, db, **({'innodb_fill_factor': ff} if kind == 'mysql' else {}))
            el, _ = timed(out, kind, label + ', cold', it, lambda: db.rows(q))
        for it in range(1, TRUNS + 1):
            el2, _ = timed(out, kind, label + ', warm', it, lambda: db.rows(q))
        say(f'  {kind:9s} {label:25s} {size} MB  cold {el:.3f} s  warm {el2:.3f} s')
        drop(db, 'lineitem'); db.close()


FUNCS = {'groupcommit': exp_groupcommit, 'checkpoint': exp_checkpoint, 'bufsize': exp_bufsize,
         'prefetch': exp_prefetch, 'fillfactor': exp_fillfactor}

if __name__ == '__main__':
    systems = os.environ.get('SYSTEMS', 'postgres mysql duckdb').split()
    for x in hist.EXPS:
        for kind in systems:
            say(f'=== {x} on {kind}')
            try:
                FUNCS[x](kind)
            except Exception as e:
                say(f'FAILED {x} on {kind}: {type(e).__name__}: {e}')
            if kind == 'duckdb':
                try:
                    os.remove(duck_path())
                except OSError:
                    pass
    pg_stop(); my_stop()
    say('done')
