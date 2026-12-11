#!/bin/bash
# Finish the 10^5 Mac runs after the 09:01 shutdown: PostgreSQL vertical partitioning + Python, then DuckDB.
source ~/dbt2data/env.sh
cd ~/Desktop/projects/DBTuneSuite2/scripts/dbt2
A=~/dbt2data/results_10_5
TIMEOUT=7200 LOG_DIR=~/dbt2data/logs_pg_10_5 ARCHIVE_DIR=$A bash run_mysql_duckdb.sh postgres vertical_partition > ~/dbt2data/run_pg_10_5_vp.out 2>&1
for f in index_on_small_table bulk_loading_data; do TIMEOUT=7200 LOG_DIR=~/dbt2data/logs_pg_10_5 ARCHIVE_DIR=$A bash run_mysql_duckdb.sh postgres $f; done > ~/dbt2data/run_pg_py_10_5.out 2>&1
TIMEOUT=7200 LOG_DIR=~/dbt2data/logs_duckdb_10_5 ARCHIVE_DIR=$A bash run_mysql_duckdb.sh duckdb > ~/dbt2data/run_duckdb_10_5_timed.out 2>&1
TIMEOUT=7200 LOG_DIR=~/dbt2data/logs_duckdb_10_5 ARCHIVE_DIR=$A bash run_mysql_duckdb.sh python duckdb > ~/dbt2data/run_duckdb_py_10_5.out 2>&1
echo ALL DONE >> ~/dbt2data/run_duckdb_py_10_5.out
