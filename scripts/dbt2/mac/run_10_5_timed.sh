#!/bin/bash
# Timed 10^5 runs of PostgreSQL and DuckDB on the Mac, after reloading from the original CSVs.
source ~/dbt2data/env.sh
cd ~/Desktop/projects/DBTuneSuite2/scripts/dbt2
REUSE_DATA=1 SMALL=100000 BIG=100000 TPCH_SF_SMALL=0.01667 TPCH_SF_BIG=0.01667 DATA_DIR=~/dbt2data/data \
  SYSTEMS="duckdb postgres" bash load_mysql_duckdb.sh > ~/dbt2data/load_10_5_timed.out 2>&1 || { echo LOAD FAILED; exit 1; }
TIMEOUT=7200 LOG_DIR=~/dbt2data/logs_pg_10_5 bash run_mysql_duckdb.sh postgres > ~/dbt2data/run_pg_10_5_timed.out 2>&1
TIMEOUT=7200 LOG_DIR=~/dbt2data/logs_duckdb_10_5 bash run_mysql_duckdb.sh duckdb > ~/dbt2data/run_duckdb_10_5_timed.out 2>&1
echo ALL DONE
