#!/usr/bin/env bash
# Part I with all five systems on one machine, all loaded from the same CSVs (the Mac's generated data),
# so Caracal and L can be compared with PostgreSQL, MySQL and DuckDB on that machine.
# 10^5 first, then 10^7 (both use the same database names).
#   PostgreSQL, MySQL, DuckDB: the first paper's scripts through run_mysql_duckdb.sh.
#   Caracal: SQL front end, with NATIVE=1 (each query also as hand-written C++, no SQL layer).
#   L: scripts/l/run_l.py.
# Caracal needs huge pages; everything else runs with them released.
#
# Usage: run_all_systems.sh <machine env file> [5] [7]     (sizes default to both)
# The env file sets the database variables (see mint/env.sh, container/env.sh) and:
#   DATA5, DATA7      CSV folders for 10^5 and 10^7 (load_mysql_duckdb.sh layout)
#   OUT               results folder
#   HUGE_CMD          command that reserves huge pages when the number is appended (no space)
#   HUGE_PAGES, CARACAL_MEM   huge pages for Caracal and its -Xmem
#   CARACAL_CONTROLLER  script that starts felis-controller;  FELIS  felis build folder
#   L_HOME            folder with the L binary l_l64
#   MYSQL_START, MYSQL_STOP   commands that start and stop the MySQL server
set -u
ENVF=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); shift
S=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)   # scripts/
source "$ENVF"
mkdir -p "$OUT"
SIZES=${@:-5 7}
say() { echo "=== $* ($(date '+%F %T'))"; }
huge() { ${HUGE_CMD}$1 > /dev/null; grep HugePages_Total /proc/meminfo; }
layout() { # Caracal and L read data_dir/index/ and data_dir/ssnum/
  local D=$1 E=$2; mkdir -p $D/index $D/ssnum
  ln -sf ../employeesindex_10_$E.csv $D/index/employeesindex_10_$E.csv
  ln -sf ../employeesssnum_10_$E.csv $D/ssnum/employeesindex_10_$E.csv
}
export FELIS

for E in $SIZES; do
  if [[ $E == 5 ]]; then
    D=$DATA5; T=7200; VPE=5
    LOADVARS="SMALL=100000 BIG=100000 TPCH_SF_SMALL=0.01667 TPCH_SF_BIG=0.01667"; BULK=""
  else
    D=$DATA7; T=14400; VPE=6   # the big vertical-partitioning table has 10^6 rows (10^7 fits nowhere)
    LOADVARS="SMALL=100000 BIG=10000000 ACCOUNT_BIG=1000000 TPCH_SF_SMALL=0.01667 TPCH_SF_BIG=1.667"; BULK="SKIP_BULK=1"
  fi
  A=$OUT/results_10_$E; L=$OUT/logs_10_$E; mkdir -p $A $L
  layout $D $E
  export TRIGGER_INPUT=$D/triggers_input.csv SMALLTABLE_DATA_DIR=$D DUCKDB_BULK_DB=$DUCKDB_DIR/bulk_lineitem \
    BULK_LINEITEM_SMALL=$D/tpch_small/lineitem.tbl BULK_LINEITEM_BIG=$D/tpch_big/lineitem.tbl

  say "10^$E: release huge pages, load PostgreSQL, MySQL, DuckDB"
  pkill -f "assembly.dest/out.jar"; pkill -f "[l]_l64 -p 5001"; huge 0
  $MYSQL_START > /dev/null 2>&1
  cd $S/dbt2
  env REUSE_DATA=1 DATA_DIR=$D $LOADVARS SYSTEMS="mysql duckdb postgres" bash load_mysql_duckdb.sh > $L/load.out 2>&1 \
    || { echo "LOAD FAILED, see $L/load.out"; exit 1; }
  grep -E "lineitem" $L/load.out
  $MYSQL_STOP > /dev/null 2>&1; sleep 3

  say "10^$E: PostgreSQL"
  env $BULK TIMEOUT=$T LOG_DIR=$L/pg ARCHIVE_DIR=$A bash run_mysql_duckdb.sh postgres > $L/run_pg.out 2>&1
  say "10^$E: MySQL"
  $MYSQL_START > /dev/null 2>&1
  TIMEOUT=$T LOG_DIR=$L/mysql ARCHIVE_DIR=$A bash run_mysql_duckdb.sh mysql > $L/run_mysql.out 2>&1
  env $BULK TIMEOUT=$T LOG_DIR=$L/mysql ARCHIVE_DIR=$A bash run_mysql_duckdb.sh python mysql > $L/run_mysql_py.out 2>&1
  $MYSQL_STOP > /dev/null 2>&1; sleep 3
  say "10^$E: DuckDB"
  TIMEOUT=$T LOG_DIR=$L/duckdb ARCHIVE_DIR=$A bash run_mysql_duckdb.sh duckdb > $L/run_duckdb.out 2>&1
  env $BULK TIMEOUT=$T LOG_DIR=$L/duckdb ARCHIVE_DIR=$A bash run_mysql_duckdb.sh python duckdb > $L/run_duckdb_py.out 2>&1

  say "10^$E: Caracal (SQL front end + native)"
  huge $HUGE_PAGES
  $CARACAL_CONTROLLER; sleep 10
  cd $S/caracal/sql
  NATIVE=1 MEM=$CARACAL_MEM TIMEOUT=$T bash run_caracal_sql.sh $E $D $A/caracal \
    clustered scanrange multipoint retrieve denorm distinct correlated > $L/run_caracal.out 2>&1
  NATIVE=1 MEM=$CARACAL_MEM TIMEOUT=$T bash run_caracal_sql.sh $VPE $D $A/caracal vpscan vppoint >> $L/run_caracal.out 2>&1
  pkill -f "assembly.dest/out.jar"

  say "10^$E: L"
  huge 0
  (cd $L_HOME && nohup ./l_l64 -p 5001 -s 8 -q > $L/l_server.log 2>&1 < /dev/null &); sleep 2
  cd $S/l
  python3 run_l.py $E $D $A/l clustered scanrange multipoint retrieve denorm distinct correlated loop > $L/run_l.out 2>&1
  python3 run_l.py $VPE $D $A/l vpscan vppoint >> $L/run_l.out 2>&1
  pkill -f "[l]_l64 -p 5001"
  say "10^$E done"
done
huge $HUGE_PAGES
say "ALL DONE"
