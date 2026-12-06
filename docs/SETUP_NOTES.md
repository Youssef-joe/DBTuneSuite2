# Setup notes: running the suite on new versions and machines

The scripts of the first DBTuneSuite paper (arXiv:2601.20015) were written for one server
(crunchy5), with its paths, user names and system versions. We moved them to a different machine
(a laptop running Linux Mint 22.1, an Ubuntu 24.04 derivative) and to newer versions, without root
access for the database systems, and checked that every experiment runs end to end on MySQL 9.7.4
and DuckDB 2.0.1 with 10^5 rows. This file lists the problems we found and how they were solved, so
that the next person extending the suite does not have to rediscover them. The original repository
(pequeniajugar/DBTuneSuite) is unchanged; all changes are in this one.

## 1. Making the scripts configurable

- The paths to the client programs, the MySQL socket and user, and the directory of the DuckDB
  database files were written into each script. They are now read from environment variables, with
  the original values kept as defaults, so the original machine needs no change.
- `scripts/dbt2/load_mysql_duckdb.sh` generates and loads every data set the experiments need, for
  MySQL and DuckDB, at two sizes:
  `BIG=... SMALL=... DATA_DIR=... bash scripts/dbt2/load_mysql_duckdb.sh` (it prints the variables to export).
- `scripts/dbt2/run_mysql_duckdb.sh all` runs every experiment (19 MySQL and 13 DuckDB shell
  scripts, 10 Python scripts), records whether each finished, and prints the mean response time per variant.
- The TPC-H data are generated with DuckDB's `dbgen` at the first paper's scale factors (see section 5).
- Known quirk: the `base_*.sh` scripts write their results to `./results` inside the experiment
  folder; the run scripts' `../results` files get only the header.

## 2. SQL and settings that differ between systems

- Several MySQL scripts used `DROP INDEX IF EXISTS` and `CREATE INDEX IF NOT EXISTS`, which MariaDB
  accepts and MySQL does not. `configure_mysql.sh` now rewrites them into statements that first check
  `information_schema.statistics`.
- The hash index experiment uses MySQL's `MEMORY` engine, whose maximum table size is set with
  `SET GLOBAL max_heap_table_size`. A global setting does not change the session that is already
  open, so the load failed with "table is full"; the script now also sets the session value.
- DuckDB 2.0's command-line client prints results in a box format by default; the scripts that parse
  its output now ask for plain output (`-noheader -list`).

## 3. Errors in individual scripts (all fixed)

- A denormalization query contained typographic quotation marks instead of SQL quotes.
- A trigger script used `read -d ''`, which returns a non-zero status and stopped the script under `set -e`.
- A data generator (`account.py`) lacked an `import`.
- `run_batch_small.py` had a typo in its first line (`mport time`).
- One vertical partitioning script (point query, small table) lacked an `if`.
- The DuckDB vertical partitioning scan scripts were copies of the point query scripts.
- One small-table script used the table, data file and results folder of the larger experiment.
- One Python client ignored the MySQL socket for one of its connections and hung.

## 4. Installing the systems without root access

- MySQL's generic Linux build (minimal tarball) needs `libaio.so.1`, which Ubuntu 24.04 renamed to
  `libaio.so.1t64`; a symbolic link in a private library directory (on `LD_LIBRARY_PATH`) is enough.
- Setting `local_infile` in the `[client]` section of the MySQL option file breaks `mysqladmin`, so it
  belongs in the `[mysql]` section.
- The data generators read the row count from standard input: `echo 100000 | python gen.py`.

## 5. Differences from the first paper's description

- The bulk loading experiments of the first paper loaded TPC-H `lineitem` tables of 120,515 and
  11,997,996 rows, that is scale factors 0.02 and 2, rather than the stated 0.01667 and 1.667. The
  loading scripts now compute the expected row count from the input file.
- The small-table scripts read the CSV columns lat/hundreds1/hundreds2 as ssnum/hundreds2/longitude,
  which differs from the paper's description (ssnumpermuted1/2). The runs work, and each update hits
  about one row. To be aligned with the first paper's authors.
- Loading row by row, or in batches of one row, takes 3 to 5 minutes per 10^5 rows in both MySQL
  (about 550 rows/s) and DuckDB (about 370 rows/s), and the DuckDB batch script with batch size 1
  writes one file per row. One run with 10^7 rows would last hours to days, so those variants are run
  on a 10^5-row sample.

## 6. Connection poolers

- pgagroal 2.1.0 stops its worker processes when PostgreSQL listens on a port of 10000 or higher, a
  bug fixed in its development version, so the experiments use a lower port.
- With pgbench, each client must have its own thread (`-j` equal to `-c`). With fewer threads, clients
  block each other while connecting, and a pooler appears to hang when it does not. The listen queue
  limits studied in the paper were found this way.

## 7. Caracal

- **Building with a current compiler.** Caracal uses the Masstree index, which relies on
  `std::unary_function`; libc++ 18 removed it, so the build fails with current Clang. Defining
  `_LIBCPP_ENABLE_CXX17_REMOVED_UNARY_BINARY_FUNCTION` restores it. The build also needs
  position-independent executables turned off (`-fno-pie`, `-no-pie`), and the build tool (SCons)
  accepts only one flag per variable. The controller builds with JDK 11; BenchBase, used for
  PostgreSQL, needs JDK 23 or later.
- **Running on one machine.** Caracal allocates its memory pools from Linux huge pages and generates
  all transactions of a run before the run starts. The YCSB experiments needed about 1,664 huge pages
  of 2 MB and TPC-C with 8 warehouses about 2,816; with fewer, Caracal fails at start-up. Huge pages
  must be reserved at boot, before memory is fragmented (`vm.nr_hugepages`), and released
  (`sysctl -w vm.nr_hugepages=0`) before running other systems such as MySQL.
- **Silent misreadings.** The skew factor is read as an integer percent: `-XYcsbSkewFactor90` means
  theta = 0.9, and a fractional value is read as 0 without a warning. The log path must be absolute.
- **The same keys for both systems.** Caracal generates its keys inside the engine. So that PostgreSQL
  sees exactly the same transactions, `scripts/caracal/gen_keys.py` reimplements Caracal's Zipfian key
  generator, including its rule that skips keys whose lowest bits are all zero, and the key sets are
  stored in PostgreSQL.
- **Warm-up.** The first Caracal run after starting is slower than the others, so each set of runs
  discards one warm-up run.
- **No durability.** This fork keeps everything in memory: no log, no fsync, no recovery. PostgreSQL
  was therefore run with `synchronous_commit = off` in the comparison.

## 8. Machine housekeeping (laptop)

- Keep the laptop on the charger and prevent sleep during runs.
- After a reboot, stop anything else holding the MySQL port, release the huge pages, then start MySQL.
