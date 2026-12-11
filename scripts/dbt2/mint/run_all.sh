#!/usr/bin/env bash
# Part I on the Mint laptop, all five systems on the same data as the Mac (the Mac's generated CSVs,
# copied to ~/dbt/mdata5 and ~/dbt/mdata7), so Caracal and L can be compared with PostgreSQL, MySQL and
# DuckDB on one machine. 10^5 first, then 10^7 (both use the same database names).
#   PostgreSQL, MySQL, DuckDB: the first paper's scripts (run_mysql_duckdb.sh), as on the Mac.
#   Caracal: SQL front end, with NATIVE=1 (each query also as hand-written C++, no SQL layer).
#   L: scripts/l/run_l.py.
# Huge pages: Caracal needs 2816 reserved (5.5 GB); everything else runs with them released.
# Usage: run_all.sh [5] [7]   (default: both)
set -u
R=${R:-$HOME/dbt/DBTuneSuite2-main}; S=$R/scripts
source $S/dbt2/mint/env.sh
OUT=${OUT:-$HOME/dbt/mint_results}; mkdir -p $OUT
SIZES=${@:-5 7}
say() { echo "=== $* ($(date '+%F %T'))"; }
huge() { sudo -n /usr/sbin/sysctl -w vm.nr_hugepages=$1 > /dev/null; grep HugePages_Total /proc/meminfo; }
mysql_up() { $HOME/dbt/mysql/start.sh > /dev/null 2>&1; }
mysql_down() { $HOME/dbt/mysql/stop.sh > /dev/null 2>&1; sleep 3; }
layout() { # Caracal and L read data_dir/index/ and data_dir/ssnum/
  local D=$1 E=$2; mkdir -p $D/index $D/ssnum
  ln -sf ../employeesindex_10_$E.csv $D/index/employeesindex_10_$E.csv
  ln -sf ../employeesssnum_10_$E.csv $D/ssnum/employeesindex_10_$E.csv
}

for E in $SIZES; do
  if [[ $E == 5 ]]; then
    D=$HOME/dbt/mdata5; T=7200
    LOADVARS="SMALL=100000 BIG=100000 TPCH_SF_SMALL=0.01667 TPCH_SF_BIG=0.01667"; BULK=""
  else
    D=$HOME/dbt/mdata7; T=14400
    LOADVARS="SMALL=100000 BIG=10000000 ACCOUNT_BIG=1000000 TPCH_SF_SMALL=0.01667 TPCH_SF_BIG=1.667"; BULK="SKIP_BULK=1"
  fi
  A=$OUT/results_10_$E; L=$OUT/logs_10_$E; mkdir -p $A $L
  layout $D $E
  export TRIGGER_INPUT=$D/triggers_input.csv SMALLTABLE_DATA_DIR=$D DUCKDB_BULK_DB=$DUCKDB_DIR/bulk_lineitem \
    BULK_LINEITEM_SMALL=$D/tpch_small/lineitem.tbl BULK_LINEITEM_BIG=$D/tpch_big/lineitem.tbl

  say "10^$E: release huge pages, load PostgreSQL, MySQL, DuckDB"
  pkill -f "assembly.dest/out.jar"; pkill -f "[l]_l64 -p 5001"; huge 0
  mysql_up
  cd $S/dbt2
  env REUSE_DATA=1 DATA_DIR=$D $LOADVARS SYSTEMS="mysql duckdb postgres" bash load_mysql_duckdb.sh > $L/load.out 2>&1 \
    || { echo "LOAD FAILED, see $L/load.out"; exit 1; }
  grep -E "lineitem|rows" $L/load.out | head -5
  mysql_down

  say "10^$E: PostgreSQL"
  env $BULK TIMEOUT=$T LOG_DIR=$L/pg ARCHIVE_DIR=$A bash run_mysql_duckdb.sh postgres > $L/run_pg.out 2>&1
  say "10^$E: MySQL"
  mysql_up
  TIMEOUT=$T LOG_DIR=$L/mysql ARCHIVE_DIR=$A bash run_mysql_duckdb.sh mysql > $L/run_mysql.out 2>&1
  env $BULK TIMEOUT=$T LOG_DIR=$L/mysql ARCHIVE_DIR=$A bash run_mysql_duckdb.sh python mysql > $L/run_mysql_py.out 2>&1
  mysql_down
  say "10^$E: DuckDB"
  TIMEOUT=$T LOG_DIR=$L/duckdb ARCHIVE_DIR=$A bash run_mysql_duckdb.sh duckdb > $L/run_duckdb.out 2>&1
  env $BULK TIMEOUT=$T LOG_DIR=$L/duckdb ARCHIVE_DIR=$A bash run_mysql_duckdb.sh python duckdb > $L/run_duckdb_py.out 2>&1

  say "10^$E: Caracal (SQL front end + native)"
  huge 2816
  $HOME/caracal/start-controller.sh; sleep 8
  cd $S/caracal/sql
  NATIVE=1 MEM=3G TIMEOUT=$T bash run_caracal_sql.sh $E $D $A/caracal clustered scanrange multipoint retrieve denorm distinct correlated > $L/run_caracal.out 2>&1
  VPE=$E; [[ $E == 7 ]] && VPE=6   # the big vertical-partitioning table has 10^6 rows
  NATIVE=1 MEM=3G TIMEOUT=$T bash run_caracal_sql.sh $VPE $D $A/caracal vpscan vppoint >> $L/run_caracal.out 2>&1
  pkill -f "assembly.dest/out.jar"

  say "10^$E: L"
  huge 0
  (cd $HOME/l && nohup ./l_l64 -p 5001 -s 8 -q > $L/l_server.log 2>&1 < /dev/null &); sleep 2
  cd $S/l
  python3 run_l.py $E $D $A/l clustered scanrange multipoint retrieve denorm distinct correlated loop > $L/run_l.out 2>&1
  python3 run_l.py $VPE $D $A/l vpscan vppoint >> $L/run_l.out 2>&1
  pkill -f "[l]_l64 -p 5001"
  say "10^$E done"
done
huge 2816
say "ALL DONE"
