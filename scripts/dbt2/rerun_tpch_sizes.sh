#!/usr/bin/env bash
# Rerun the TPC-H experiments at the first paper's lineitem sizes, on all five systems:
#   small: sf=0.02 -> 120,515 lineitem rows      big: sf=2 -> 11,997,996 rows
# (our earlier sf 0.01667 / 1.667 gave ~100k / 6,001,215: dbgen ignores the fraction above 1).
# Experiments: retrieve_needed_columns, denormalization, looping_in_stored_procedures (PostgreSQL, MySQL;
# DuckDB has no stored procedures), the same three on L, retrieve + denormalization on Caracal
# (SQL front end and native), and bulk_loading_data (PostgreSQL, MySQL, DuckDB; last, it is the slowest).
# TPC-H dbgen is deterministic, so each machine generates its own copy.
#
# Usage: rerun_tpch_sizes.sh <machine env file> [small] [big]     (default: both)
# STEPS (default "load pg mysql duckdb caracal l bulk") picks what runs.
# Results: $OUT/tpch_sizes/{results,logs}_{small,big}; data in $TPCH_DATA (default $OUT/../tpch_sizes_data).
set -u
ENVF=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); shift
S=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)   # scripts/
source "$ENVF"
TPCH_DATA=${TPCH_DATA:-$(dirname "$OUT")/tpch_sizes_data}
R=$OUT/tpch_sizes; mkdir -p "$R"
STEPS=${STEPS:-load pg mysql duckdb caracal l bulk}
step() { [[ " $STEPS " == *" $1 "* ]]; }
say() { echo "=== $* ($(date '+%F %T'))"; }
hp_total() { awk '/HugePages_Total/{print $2}' /proc/meminfo; }
huge() { local i; for i in 1 2 3 4 5 6; do ${HUGE_CMD}$1 > /dev/null 2>&1; (( $(hp_total) >= $1 )) && return 0; sync; sleep 5; done; (( $(hp_total) >= $1 )); }
export FELIS
TPCH_EXPS="retrieve_needed_columns denormalization looping_in_stored_procedures"

for P in ${@:-small big}; do
  D=$TPCH_DATA/$P; mkdir -p $D
  if [[ $P == small ]]; then E=5; SF_S=0.02; SF_B=0.02; T=7200
  else E=7; SF_S=0.02; SF_B=2; T=14400; fi
  A=$R/results_$P; L=$R/logs_$P; mkdir -p $A $L
  export DUCKDB_BULK_DB=$DUCKDB_DIR/bulk_lineitem BULK_LINEITEM_SMALL=$D/tpch_small/lineitem.tbl BULK_LINEITEM_BIG=$D/tpch_big/lineitem.tbl
  pkill -f "assembly.dest/out.jar"; pkill -f "[l]_l64 -p 5001"; huge 0
  cd $S/dbt2

  if step load; then
    say "$P: generate TPC-H (sf $SF_S / $SF_B) and load PostgreSQL, MySQL, DuckDB"
    $MYSQL_START > /dev/null 2>&1
    env DATA_DIR=$D TPCH_SF_SMALL=$SF_S TPCH_SF_BIG=$SF_B SYSTEMS="mysql duckdb postgres" \
      bash load_mysql_duckdb.sh tpch bulk > $L/load.out 2>&1 || { echo "LOAD FAILED, see $L/load.out"; exit 1; }
    grep -E "lineitem" $L/load.out
    $MYSQL_STOP > /dev/null 2>&1; sleep 3
  fi
  for X in $TPCH_EXPS; do
    if step pg; then say "$P: PostgreSQL $X"
      TIMEOUT=$T LOG_DIR=$L/pg ARCHIVE_DIR=$A bash run_mysql_duckdb.sh postgres $X >> $L/run_pg.out 2>&1; fi
  done
  if step mysql; then
    $MYSQL_START > /dev/null 2>&1
    for X in $TPCH_EXPS; do say "$P: MySQL $X"
      TIMEOUT=$T LOG_DIR=$L/mysql ARCHIVE_DIR=$A bash run_mysql_duckdb.sh mysql $X >> $L/run_mysql.out 2>&1; done
    $MYSQL_STOP > /dev/null 2>&1; sleep 3
  fi
  if step duckdb; then
    for X in retrieve_needed_columns denormalization; do say "$P: DuckDB $X"
      TIMEOUT=$T LOG_DIR=$L/duckdb ARCHIVE_DIR=$A bash run_mysql_duckdb.sh duckdb $X >> $L/run_duckdb.out 2>&1; done
  fi

  if step caracal; then
    say "$P: Caracal retrieve, denorm (SQL front end + native)"
    if ! huge $HUGE_PAGES; then echo "CARACAL SKIPPED: could not reserve $HUGE_PAGES huge pages"; else
      $CARACAL_CONTROLLER; sleep 10
      (cd $S/caracal/sql && NATIVE=1 MEM=$CARACAL_MEM TIMEOUT=$T bash run_caracal_sql.sh $E $D $A/caracal retrieve denorm) > $L/run_caracal.out 2>&1
      tail -5 $L/run_caracal.out
      pkill -f "assembly.dest/out.jar"
    fi
    huge 0
  fi

  if step l; then
    say "$P: L retrieve, denorm, loop"
    (cd $L_HOME && nohup ./l_l64 -p 5001 -s 8 -q > $L/l_server.log 2>&1 < /dev/null &); sleep 2
    (cd $S/l && python3 run_l.py $E $D $A/l retrieve denorm loop) > $L/run_l.out 2>&1
    tail -5 $L/run_l.out
    pkill -f "[l]_l64 -p 5001"
  fi

  if step bulk; then
    say "$P: bulk loading (PostgreSQL, MySQL, DuckDB)"
    if [[ $P == big ]]; then
      # As the first paper at 10^7: direct path and batches of 20,000+ rows, no row-by-row INSERT; DuckDB reads the
      # big file (path.py: COPY only, batches from batch.py); the *_small scripts already ran in the small pass.
      export ROW_BY_ROW=0 BULK_LINEITEM=$BULK_LINEITEM_BIG DUCKDB_PATH_BATCH=0 BULK_BATCH_SIZES="20000 40000 60000 80000 100000"
      export SKIP_SCRIPTS="${SKIP_SCRIPTS:-} bulk_loading_data/postgres/run_direct_path_small.py bulk_loading_data/postgres/run_batch_small.py bulk_loading_data/mysql/run_path_direct_small.py bulk_loading_data/mysql/run_batch_small.py"
    fi
    TIMEOUT=$T LOG_DIR=$L/bulk ARCHIVE_DIR=$A bash run_mysql_duckdb.sh postgres bulk_loading_data >> $L/run_bulk.out 2>&1
    $MYSQL_START > /dev/null 2>&1
    TIMEOUT=$T LOG_DIR=$L/bulk ARCHIVE_DIR=$A bash run_mysql_duckdb.sh python bulk_loading_data >> $L/run_bulk.out 2>&1
    $MYSQL_STOP > /dev/null 2>&1; sleep 3
  fi
  say "$P done"
done
[[ -n "${HUGE_PAGES:-}" ]] && huge $HUGE_PAGES
say "ALL DONE"
