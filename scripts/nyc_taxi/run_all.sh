#!/usr/bin/env bash
# NYC Taxi Q1-Q4 on all five systems, 10^5 then 10^7 trips, from the same CSVs (prepare_data.sh).
# Usage: run_all.sh <machine env file (scripts/dbt2/{container,mint}/env.sh)> <taxi data dir> [5] [7]
# STEPS (default "load pg mysql duckdb caracal l"). Results: $OUT/nyc_taxi/{results,logs}_10_E.
set -u
ENVF=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); TD=$(cd "$2" && pwd); shift 2
H=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); S=$(cd "$H/.." && pwd)
source "$ENVF"
R=$OUT/nyc_taxi; STEPS=${STEPS:-load pg mysql duckdb caracal l}
step() { [[ " $STEPS " == *" $1 "* ]]; }
say() { echo "=== $* ($(date '+%F %T'))"; }
hp_total() { awk '/HugePages_Total/{print $2}' /proc/meminfo; }
huge() { local i; for i in 1 2 3 4 5 6; do ${HUGE_CMD}$1 > /dev/null 2>&1; (( $(hp_total) >= $1 )) && return 0; sync; sleep 5; done; (( $(hp_total) >= $1 )); }
mean() { awk -F, 'FNR>1 && $3>1 {k=$1" "$2; s[k]+=$5; n[k]++} END {for (k in s) printf "    %-24s %.4f s\n", k, s[k]/n[k]}' "$@" | sort; }
sql() { # sql <system> <E>: run_<system>.sh, keep its CSV
  ( cd $H && rm -rf results && timeout ${TIMEOUT:-7200} bash run_$1.sh $2 ) > $L/$1.log 2>&1
  echo "  $1 exit $?"; cp $H/results/*.csv $A/ 2>/dev/null; mean $H/results/*.csv; }
export FELIS

for E in ${@:-5 7}; do
  A=$R/results_10_$E; L=$R/logs_10_$E; mkdir -p $A $L
  pkill -f "assembly.dest/out.jar"; pkill -f "[l]_l64 -p 5001"; huge 0
  if step load; then say "10^$E: load"
    $MYSQL_START > /dev/null 2>&1
    bash $H/load.sh $TD $E postgres mysql duckdb > $L/load.out 2>&1 || { echo "LOAD FAILED, see $L/load.out"; cat $L/load.out; exit 1; }
    cat $L/load.out; $MYSQL_STOP > /dev/null 2>&1; sleep 3
  fi
  step pg && { say "10^$E: PostgreSQL"; sql postgres $E; }
  step mysql && { say "10^$E: MySQL"; $MYSQL_START > /dev/null 2>&1; sql mysql $E; $MYSQL_STOP > /dev/null 2>&1; sleep 3; }
  step duckdb && { say "10^$E: DuckDB"; sql duckdb $E; }
  if step caracal; then say "10^$E: Caracal (SQL front end)"
    if ! huge $HUGE_PAGES; then echo "  CARACAL SKIPPED: no huge pages"; else
      $CARACAL_CONTROLLER; sleep 10
      (cd $S/caracal/sql && MEM=$CARACAL_MEM TIMEOUT=${TIMEOUT:-7200} bash run_caracal_sql.sh $E $TD $A/caracal taxi) > $L/caracal.out 2>&1
      tail -6 $L/caracal.out; pkill -f "assembly.dest/out.jar"
    fi; huge 0
  fi
  if step l; then say "10^$E: L"
    (cd $L_HOME && nohup ./l_l64 -p 5001 -s 8 -q > $L/l_server.log 2>&1 < /dev/null &); sleep 2
    (cd $S/l && python3 run_l.py $E $TD $A/l taxi) > $L/l.out 2>&1; tail -9 $L/l.out
    pkill -f "[l]_l64 -p 5001"
  fi
done
[[ -n "${HUGE_PAGES:-}" ]] && huge $HUGE_PAGES
say "ALL DONE"
