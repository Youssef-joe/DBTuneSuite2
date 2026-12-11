#!/bin/bash
# MySQL 9.7.4 Part I runs on the Mac, after PostgreSQL/DuckDB: 10^5, then 10^7 (same CSVs as PG/DuckDB).
source ~/dbt2data/env.sh; source ~/dbt2data/env_mysql.sh
~/dbt2data/mysql/start.sh || exit 1
cd ~/Desktop/projects/DBTuneSuite2/scripts/dbt2
# 10^5
A=~/dbt2data/results_10_5
REUSE_DATA=1 SMALL=100000 BIG=100000 TPCH_SF_SMALL=0.01667 TPCH_SF_BIG=0.01667 DATA_DIR=~/dbt2data/data \
  SYSTEMS=mysql bash load_mysql_duckdb.sh > ~/dbt2data/load_mysql_10_5.out 2>&1 || { echo LOAD FAILED >> ~/dbt2data/load_mysql_10_5.out; exit 1; }
TIMEOUT=7200 LOG_DIR=~/dbt2data/logs_mysql_10_5 ARCHIVE_DIR=$A bash run_mysql_duckdb.sh mysql > ~/dbt2data/run_mysql_10_5.out 2>&1
TIMEOUT=7200 LOG_DIR=~/dbt2data/logs_mysql_10_5 ARCHIVE_DIR=$A bash run_mysql_duckdb.sh python mysql > ~/dbt2data/run_mysql_py_10_5.out 2>&1
# 10^7: needs the CSVs from run_10_7.sh and free disk
[[ -f ~/dbt2data/data_10_7/triggers_input.csv ]] || { echo "no 10^7 data" > ~/dbt2data/run_mysql_10_7.out; exit 1; }
free=$(df -g ~ | awk 'NR==2{print $4}')
[[ $free -ge 25 ]] || { echo "only ${free} GB free, 10^7 MySQL load skipped" > ~/dbt2data/run_mysql_10_7.out; exit 1; }
A=~/dbt2data/results_10_7
REUSE_DATA=1 DATA_DIR=~/dbt2data/data_10_7 SMALL=100000 BIG=10000000 ACCOUNT_BIG=1000000 TPCH_SF_SMALL=0.01667 TPCH_SF_BIG=1.667 \
  SYSTEMS=mysql bash load_mysql_duckdb.sh > ~/dbt2data/load_mysql_10_7.out 2>&1 || { echo LOAD FAILED >> ~/dbt2data/load_mysql_10_7.out; exit 1; }
export TRIGGER_INPUT=~/dbt2data/data_10_7/triggers_input.csv SMALLTABLE_DATA_DIR=~/dbt2data/data_10_7
TIMEOUT=14400 LOG_DIR=~/dbt2data/logs_mysql_10_7 ARCHIVE_DIR=$A bash run_mysql_duckdb.sh mysql > ~/dbt2data/run_mysql_10_7.out 2>&1
SKIP_BULK=1 TIMEOUT=14400 LOG_DIR=~/dbt2data/logs_mysql_10_7 ARCHIVE_DIR=$A bash run_mysql_duckdb.sh python mysql > ~/dbt2data/run_mysql_py_10_7.out 2>&1
echo ALL DONE >> ~/dbt2data/run_mysql_py_10_7.out
