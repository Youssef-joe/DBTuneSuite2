#!/bin/bash
# Rerun after the configure_mysql.sh / MYSQL_HOST fix: MySQL shell experiments at 10^7 then 10^5; DuckDB batch.py at 10^5.
source ~/dbt2data/env.sh; source ~/dbt2data/env_mysql.sh
~/dbt2data/mysql/start.sh || exit 1
cd ~/Desktop/projects/DBTuneSuite2/scripts/dbt2
( export TRIGGER_INPUT=~/dbt2data/data_10_7/triggers_input.csv SMALLTABLE_DATA_DIR=~/dbt2data/data_10_7
  TIMEOUT=14400 LOG_DIR=~/dbt2data/logs_mysql_10_7 ARCHIVE_DIR=~/dbt2data/results_10_7 bash run_mysql_duckdb.sh mysql > ~/dbt2data/run_mysql_10_7.out 2>&1 )
REUSE_DATA=1 SMALL=100000 BIG=100000 TPCH_SF_SMALL=0.01667 TPCH_SF_BIG=0.01667 DATA_DIR=~/dbt2data/data \
  SYSTEMS=mysql bash load_mysql_duckdb.sh > ~/dbt2data/load_mysql_10_5.out 2>&1 || { echo LOAD FAILED >> ~/dbt2data/load_mysql_10_5.out; exit 1; }
TIMEOUT=7200 LOG_DIR=~/dbt2data/logs_mysql_10_5 ARCHIVE_DIR=~/dbt2data/results_10_5 bash run_mysql_duckdb.sh mysql > ~/dbt2data/run_mysql_10_5.out 2>&1
TIMEOUT=7200 LOG_DIR=~/dbt2data/logs_duckdb_10_5 ARCHIVE_DIR=~/dbt2data/results_10_5 bash run_mysql_duckdb.sh python duckdb/batch > ~/dbt2data/run_duckdb_batch_10_5.out 2>&1
echo ALL DONE >> ~/dbt2data/run_duckdb_batch_10_5.out
