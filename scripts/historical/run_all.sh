#!/usr/bin/env bash
# The historical-only experiments (hist.py) on PostgreSQL, MySQL and DuckDB on one machine.
# Query experiments at 10^5 and 10^7; the concurrent ones (their sizes do not depend on E) once, with the 10^5 run.
# Usage: run_all.sh <machine env file>   (DATA5 DATA7 OUT, the connection variables; MYSQL_START, PostgreSQL running)
# Results: $OUT/historical/results_10_<E>/
set -u
source "$1"
H=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export TPCH5=${TPCH5:-$DATA5/tpch_small} TPCH7=${TPCH7:-$DATA7/tpch_big}
export INSERTPTS_INSERTS=${INSERTPTS_INSERTS:-10000}
Q=${QUERY_EXPS:-views superlin matview approx}
C=${CONC_EXPS:-counter locking insertpts isolation}
for E in 5 7; do
  R=$OUT/historical/results_10_$E; mkdir -p $R
  X=$Q; [[ $E == 5 ]] && X="$Q $C"
  echo "=== 10^$E: $X ($(date '+%F %T'))"
  python3 $H/hist.py $E $R $X 2>&1 | grep -v "^\s*$"
  rm -rf $R/work
done
echo "=== HISTORICAL DONE ($(date '+%F %T'))"
