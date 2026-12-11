#!/bin/bash
# Resume the DuckDB every-row (-csv) rerun after the 2026-12-11 restart:
# rest of 10^7 (denormalization, vertical partitioning), then all of 10^5.
source ~/dbt2data/env.sh
cd ~/Desktop/projects/DBTuneSuite2/scripts/dbt2
for f in denormalization vertical_partition; do
  TIMEOUT=14400 LOG_DIR=~/dbt2data/logs_duckdb_10_7_csv ARCHIVE_DIR=~/dbt2data/results_10_7 bash run_mysql_duckdb.sh duckdb "$f" >> ~/dbt2data/run_duckdb_10_7.out 2>&1
done
echo "10^7 DONE $(date)" >> ~/dbt2data/run_duckdb_10_7.out
REUSE_DATA=1 SMALL=100000 BIG=100000 TPCH_SF_SMALL=0.01667 TPCH_SF_BIG=0.01667 DATA_DIR=~/dbt2data/data \
  SYSTEMS=duckdb bash load_mysql_duckdb.sh > ~/dbt2data/load_duckdb_10_5.out 2>&1 || { echo LOAD FAILED >> ~/dbt2data/load_duckdb_10_5.out; exit 1; }
TIMEOUT=7200 LOG_DIR=~/dbt2data/logs_duckdb_10_5_csv ARCHIVE_DIR=~/dbt2data/results_10_5 bash run_mysql_duckdb.sh duckdb > ~/dbt2data/run_duckdb_10_5_csv.out 2>&1
echo "ALL DONE $(date)" >> ~/dbt2data/run_duckdb_10_5_csv.out
