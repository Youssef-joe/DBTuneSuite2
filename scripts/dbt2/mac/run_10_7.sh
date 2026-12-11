#!/bin/bash
# 10^7 runs on the Mac (PostgreSQL, DuckDB): big tables 10^7 rows, TPC-H SF 1.667,
# vertical-partitioning account table 10^6 (10^7 does not fit on disk; same as Caracal and L).
# Row-by-row bulk loading is not repeated at 10^7 (hours per run); the 10^5 results cover it.
set -o pipefail
source ~/dbt2data/env.sh
cd ~/Desktop/projects/DBTuneSuite2/scripts/dbt2
A=~/dbt2data/results_10_7; mkdir -p $A ~/dbt2data/data_10_7
DATA_DIR=~/dbt2data/data_10_7 SMALL=100000 BIG=10000000 ACCOUNT_BIG=1000000 TPCH_SF_SMALL=0.01667 TPCH_SF_BIG=1.667 \
  SYSTEMS="duckdb postgres" bash load_mysql_duckdb.sh > ~/dbt2data/load_10_7.out 2>&1 || { echo LOAD FAILED >> ~/dbt2data/load_10_7.out; exit 1; }
export TRIGGER_INPUT=~/dbt2data/data_10_7/triggers_input.csv SMALLTABLE_DATA_DIR=~/dbt2data/data_10_7
SKIP_BULK=1 TIMEOUT=14400 LOG_DIR=~/dbt2data/logs_pg_10_7 ARCHIVE_DIR=$A bash run_mysql_duckdb.sh postgres > ~/dbt2data/run_pg_10_7.out 2>&1
TIMEOUT=14400 LOG_DIR=~/dbt2data/logs_duckdb_10_7 ARCHIVE_DIR=$A bash run_mysql_duckdb.sh duckdb > ~/dbt2data/run_duckdb_10_7.out 2>&1
echo ALL DONE >> ~/dbt2data/run_duckdb_10_7.out
