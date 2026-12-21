#!/usr/bin/env bash
# Rerun every Caracal experiment with the three SQL front ends and the native plans:
#   caracal         SQLite over Caracal (virtual tables; key pushdown; hash lookups for joins)
#   caracal_duckdb  DuckDB over Caracal (table function scans; hash joins and aggregation)
#   caracal_auto    routed: statements whose SQLite plan uses Caracal's key index go to SQLite,
#                   all others to DuckDB
#   caracal_native  hand-written C++ over Caracal (where a block has a "-- native:" plan)
# Experiments, at 10^5 and 10^7 (vertical partitioning at 10^5 and 10^6, as before):
#   clustered scanrange multipoint distinct correlated vpscan vppoint (first-paper data, DATA5/DATA7),
#   retrieve denorm (TPC-H at the first paper's lineitem sizes, TPCH_DATA), taxi (TAXI_DATA).
# felis must be built with DUCKDB_DIR (see scripts/dbt2/container/Dockerfile).
#
# Usage: rerun_frontends.sh <machine env file> [5] [7]   (default: both)
# Env: SKIP="7:retrieve 7:denorm" skips experiments; TPCH_DATA (folder with tpch_small/ and tpch_big/),
#      TAXI_DATA (folder with taxi_10_5.csv, taxi_10_7.csv), DBTUNE_DUCKDB_MEMORY (e.g. 1200MB).
# Results: $OUT/caracal_frontends/results_10_E/caracal/caracal_<experiment>_10_E.{csv,log}
set -u
ENVF=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); shift
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$ENVF"
R=$OUT/caracal_frontends; mkdir -p "$R"
TPCH_DATA=${TPCH_DATA:-$(dirname "$OUT")/tpch_sizes_data/big}
TAXI_DATA=${TAXI_DATA:?set TAXI_DATA}
SKIP=${SKIP:-}
ALL="sqlite duckdb auto"
say() { echo "=== $* ($(date '+%F %T'))"; }
hp_total() { awk '/HugePages_Total/{print $2}' /proc/meminfo; }
huge() { local i; for i in 1 2 3 4 5 6; do ${HUGE_CMD}$1 > /dev/null 2>&1; (( $(hp_total) >= $1 )) && return 0; sync; sleep 5; done; (( $(hp_total) >= $1 )); }
controller() {
  pkill -f "assembly.dest/out.jar"; sleep 1; $CARACAL_CONTROLLER > /dev/null 2>&1
  local i; for i in $(seq 60); do (echo > /dev/tcp/127.0.0.1/3148) 2>/dev/null && break; sleep 1; done; sleep 2
}
# one <E> <data dir> <engines> <experiment...>
one() {
  local e=$1 d=$2 eng=$3; shift 3
  local x todo=""
  for x in "$@"; do [[ " $SKIP " == *" $E:$x "* ]] && echo "SKIPPED $E:$x" || todo="$todo $x"; done
  [[ -z $todo ]] && return
  say "10^$E:$todo (engines: $eng)"
  controller
  (cd $HERE && DBTUNE_ENGINES="$eng" NATIVE=1 MEM=$CARACAL_MEM TIMEOUT=$T bash run_caracal_sql.sh $e $d $A $todo)
}

for E in ${@:-5 7}; do
  A=$R/results_10_$E/caracal; mkdir -p $A
  if [[ $E == 5 ]]; then D=$DATA5; T=7200; VPE=5; else D=$DATA7; T=14400; VPE=6; fi
  if ! huge $HUGE_PAGES; then echo "CARACAL SKIPPED at 10^$E: could not reserve $HUGE_PAGES huge pages"; continue; fi
  one $E $D "$ALL" clustered scanrange multipoint distinct correlated
  one $VPE $D "$ALL" vpscan
  one $VPE $D "sqlite auto" vppoint      # 1,200 key lookups: DuckDB alone would scan the table for each
  one $E $TPCH_DATA "$ALL" retrieve denorm
  one $E $TAXI_DATA "$ALL" taxi
  pkill -f "assembly.dest/out.jar"
done
huge 0
say "done"
