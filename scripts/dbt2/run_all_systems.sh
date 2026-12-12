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
#   EVICT_DIRS        (optional) folders whose files are dropped from the page cache before Caracal
#                     reserves huge pages (default: DATA5 DATA7 DUCKDB_DIR)
# STEPS chooses what runs (default "load pg mysql duckdb caracal l"); e.g. STEPS=caracal reruns Caracal alone.
set -u
ENVF=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); shift
S=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)   # scripts/
source "$ENVF"
mkdir -p "$OUT"
SIZES=${@:-5 7}
say() { echo "=== $* ($(date '+%F %T'))"; }
STEPS=${STEPS:-load pg mysql duckdb caracal l}
step() { [[ " $STEPS " == *" $1 "* ]]; }
hp_total() { awk '/HugePages_Total/{print $2}' /proc/meminfo; }
# Files cached by the loads can keep the kernel from finding enough free memory for huge pages
# (on Mint, 173 of 2816 after the 10^5 loads), and Caracal then crashes at start.
# So drop our files from the cache (no root needed: posix_fadvise DONTNEED) and retry.
evict() {
  sync
  python3 - ${EVICT_DIRS:-$DATA5 $DATA7 ${DUCKDB_DIR:-}} <<'PY'
import os, sys
for top in sys.argv[1:]:
    for root, _, files in os.walk(top):
        for f in files:
            try:
                fd = os.open(os.path.join(root, f), os.O_RDONLY)
                os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED); os.close(fd)
            except OSError: pass
PY
}
huge() {
  local want=$1 i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    ${HUGE_CMD}$want > /dev/null 2>&1
    (( $(hp_total) >= want )) && break
    evict; sleep 5
  done
  grep HugePages_Total /proc/meminfo
  (( $(hp_total) >= want ))
}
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

  pkill -f "assembly.dest/out.jar"; pkill -f "[l]_l64 -p 5001"; huge 0
  cd $S/dbt2
  if step load; then
  say "10^$E: load PostgreSQL, MySQL, DuckDB"
  $MYSQL_START > /dev/null 2>&1
  env REUSE_DATA=1 DATA_DIR=$D $LOADVARS SYSTEMS="mysql duckdb postgres" bash load_mysql_duckdb.sh > $L/load.out 2>&1 \
    || { echo "LOAD FAILED, see $L/load.out"; exit 1; }
  grep -E "lineitem" $L/load.out
  $MYSQL_STOP > /dev/null 2>&1; sleep 3
  fi

  if step pg; then
  say "10^$E: PostgreSQL"
  env $BULK TIMEOUT=$T LOG_DIR=$L/pg ARCHIVE_DIR=$A bash run_mysql_duckdb.sh postgres > $L/run_pg.out 2>&1
  fi
  if step mysql; then
  say "10^$E: MySQL"
  $MYSQL_START > /dev/null 2>&1
  # at 10^7 hash_vs_btree turns the 10^7-row employees table into a MEMORY table (limit 16 GB):
  # mysqld grew to 7 GB on Mint and 21.7 GB in the container and was killed. Not a Part I experiment.
  [[ $E == 7 ]] && MSKIP="hash_vs_btree_point hash_vs_btree_multipoint hash_vs_btree_range" || MSKIP=""
  SKIP_DIRS="$MSKIP" TIMEOUT=$T LOG_DIR=$L/mysql ARCHIVE_DIR=$A bash run_mysql_duckdb.sh mysql > $L/run_mysql.out 2>&1
  env $BULK TIMEOUT=$T LOG_DIR=$L/mysql ARCHIVE_DIR=$A bash run_mysql_duckdb.sh python mysql > $L/run_mysql_py.out 2>&1
  $MYSQL_STOP > /dev/null 2>&1; sleep 3
  fi
  if step duckdb; then
  say "10^$E: DuckDB"
  TIMEOUT=$T LOG_DIR=$L/duckdb ARCHIVE_DIR=$A bash run_mysql_duckdb.sh duckdb > $L/run_duckdb.out 2>&1
  env $BULK TIMEOUT=$T LOG_DIR=$L/duckdb ARCHIVE_DIR=$A bash run_mysql_duckdb.sh python duckdb > $L/run_duckdb_py.out 2>&1
  fi

  if step caracal; then
  say "10^$E: Caracal (SQL front end + native)"
  if ! huge $HUGE_PAGES; then echo "CARACAL SKIPPED: could not reserve $HUGE_PAGES huge pages"; else
  $CARACAL_CONTROLLER; sleep 10
  cd $S/caracal/sql
  NATIVE=1 MEM=$CARACAL_MEM TIMEOUT=$T bash run_caracal_sql.sh $E $D $A/caracal \
    clustered scanrange multipoint retrieve denorm distinct correlated > $L/run_caracal.out 2>&1
  NATIVE=1 MEM=$CARACAL_MEM TIMEOUT=$T bash run_caracal_sql.sh $VPE $D $A/caracal vpscan vppoint >> $L/run_caracal.out 2>&1
  pkill -f "assembly.dest/out.jar"
  fi; fi

  if step l; then
  say "10^$E: L"
  huge 0
  (cd $L_HOME && nohup ./l_l64 -p 5001 -s 8 -q > $L/l_server.log 2>&1 < /dev/null &); sleep 2
  cd $S/l
  python3 run_l.py $E $D $A/l clustered scanrange multipoint retrieve denorm distinct correlated loop > $L/run_l.out 2>&1
  python3 run_l.py $VPE $D $A/l vpscan vppoint >> $L/run_l.out 2>&1
  pkill -f "[l]_l64 -p 5001"
  fi
  say "10^$E done"
done
huge $HUGE_PAGES
say "ALL DONE"
