#!/usr/bin/env bash
# Rerun only loop_with_cursor on PostgreSQL (comparable set-returning-function version), 10^7 then 10^5.
# Assumes employee_big currently holds the 10^7 table (as after a full run); leaves it at 10^7 again.
# Usage: rerun_cursor.sh [machine env file]   (default: the container's env.sh; Mint: ../mint/env.sh)
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "${1:-$HERE/env.sh}"
cd "$HERE/.."
huge() { ${HUGE_CMD:-true }$1 > /dev/null 2>&1; }; huge 0   # PostgreSQL needs the memory Caracal's huge pages hold
R=$OUT/cursor_rerun; mkdir -p $R
load() { env REUSE_DATA=1 DATA_DIR=$1 SMALL=100000 BIG=$2 SYSTEMS=postgres bash load_mysql_duckdb.sh employee_big > $R/load_$3.out 2>&1; }
run() { TIMEOUT=14400 LOG_DIR=$R/logs_$1 ARCHIVE_DIR=$R/results_$1 bash run_mysql_duckdb.sh postgres loop_with_cursor; }
mkdir -p $R/logs_10_7 $R/logs_10_5
echo "=== 10^7 reload $(date '+%F %T')"; load $DATA7 10000000 10_7
echo "=== 10^7 run $(date '+%F %T')"; run 10_7
echo "=== 10^5 reload $(date '+%F %T')"; load $DATA5 100000 10_5
echo "=== 10^5 run $(date '+%F %T')"; run 10_5
echo "=== restore 10^7 $(date '+%F %T')"; load $DATA7 10000000 10_7b
huge ${HUGE_PAGES:-0}
echo "=== DONE $(date '+%F %T')"
