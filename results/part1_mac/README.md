# Part I results on the Mac (MySQL, DuckDB, PostgreSQL), 2026-12-09/11

Machine: MacBook Pro, Intel Core i9-9980HK (8 cores, 16 threads, 2.4 GHz), 32 GB RAM, macOS 26.3.1.
Systems: PostgreSQL 16.13 (Homebrew), DuckDB 2.0.1, MySQL 9.7.4 Community (Oracle's macOS x86_64
tarball, own data directory, port 3307, default settings except `local_infile=1`; see
`scripts/dbt2/mac/my.cnf`). Python 3.14.6. Sleep was blocked with `caffeinate` during the runs.

Caracal and L ran on the Mint laptop; their results are in `scripts/caracal/sql/results` and
`scripts/l/results`.

## Sizes
- `10_5/`: every table 10^5 rows (TPC-H scale factor 0.01667, 96,343 lineitem rows).
- `10_7/`: "big" tables 10^7 rows (TPC-H SF 1.667, 6,001,215 lineitem rows); the small tables of each
  experiment stay as in the first paper (10^5, or 10^3/10^4 for the small-table experiments).
  The big vertical-partitioning table (`generated2.account`) has **10^6** rows: at 10^7 each CSV is
  about 25 GB and does not fit on the disk (Caracal and L use 10^6 too).
- Row-by-row bulk loading was run at 10^5 only (it takes hours at 10^7).

All systems were loaded from the same generated CSV files (`load_mysql_duckdb.sh` with `REUSE_DATA=1`).

## Layout
- `<size>/<system>/<experiment>/`: the CSVs written by the experiment scripts (`dbms,label,iteration,
  execution_time,response_time`; 11 runs, the paper's mean uses runs 2-11) or their text output
  (vertical partitioning).
- `<size>/python/`: Python experiments (index on small table, bulk loading): CSVs and logs.
- `summaries/`: the runner's output, with the mean response time per label, and the loaders' row counts.

## How they were run
`scripts/dbt2/mac/`: `env.sh` + `env_mysql.sh`, then `run_10_5_timed.sh` and `run_10_5_rest.sh`
(10^5, PostgreSQL and DuckDB; the Mac shut down during the first one), `run_10_7.sh` (10^7, PostgreSQL
and DuckDB), `run_mysql_all.sh` and `run_mysql_rerun.sh` (MySQL; the first MySQL run's shell
experiments failed on a hard-coded connection in `configure_mysql.sh`, fixed before the rerun).
DuckDB's query experiments were rerun on 2026-12-11 with every row printed (see below):
`run_duckdb_csv.sh`, resumed after a restart by `run_duckdb_csv_resume.sh`.

## DuckDB output mode (resolved 2026-12-11)
DuckDB's CLI, in its default box mode, prints only about 40 rows of a large result, so the first DuckDB
timings did not include producing every row (retrieve_needed_columns at 10^7: 0.13 s). `base_duckdb.sh`
now runs the CLI with `-csv` (override with `DUCKDB_OUTPUT_MODE`), so every row is produced, as with
psql and mysql; retrieve_needed_columns at 10^7 is now 16.4 s (all columns) vs 5.3 s (needed columns).
All DuckDB query results here are from the `-csv` rerun. retrieve_needed_columns now uses the big TPC-H
database, as the PostgreSQL and MySQL scripts do (the original DuckDB script used the small one).
