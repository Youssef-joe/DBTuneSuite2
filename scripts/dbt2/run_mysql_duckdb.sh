#!/usr/bin/env bash
# Run the first paper's MySQL and DuckDB experiment scripts one after another and report, for each,
# whether it finished and the mean response time per label (runs 2-11, as in the paper).
#
# Usage: bash run_mysql_duckdb.sh [mysql|duckdb|python|all] [name-filter]
#   "python" runs the Python experiments (index_on_small_table, bulk_loading_data); "all" includes them.
# Needs: the environment of the machine (MYSQL_BIN, MYSQL_SOCKET, MYSQL_PASSWORD, DUCKDB_DIR, ...)
#        and the data from load_mysql_duckdb.sh. TRIGGER_INPUT for the trigger experiment;
#        SMALLTABLE_DATA_DIR, BULK_LINEITEM_SMALL/_BIG, DUCKDB_BULK_DB for the Python ones (the loader prints them).
# Each script's own results/ folder is cleared first, because base_*.sh append to it.
set -uo pipefail
S="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WHICH=${1:-all}; FILTER=${2:-}
TIMEOUT=${TIMEOUT:-3600}
LOG_DIR=${LOG_DIR:-$S/dbt2/logs}; mkdir -p "$LOG_DIR"

MYSQL_RUNS=(
  "covering_index|run_mysql.sh"
  "hash_vs_btree_point|run_mysql.sh"
  "hash_vs_btree_multipoint|run_mysql.sh"
  "hash_vs_btree_range|run_mysql.sh"
  "clustered_nonclustered_noIndex/point|run_mysql.sh"
  "clustered_nonclustered_noIndex/range|run_mysql.sh"
  "fraction_scan_win/multipoint|run_mysql.sh"
  "fraction_scan_win/range|run_mysql.sh"
  "correlated_subquery|run_mysql.sh"
  "unneeded_distinct_eliminate|run_mysql.sh"
  "retrieve_needed_columns|run_mysql.sh"
  "looping_in_stored_procedures|run_mysql.sh"
  "loop_with_cursor|run_mysql.sh"
  "denormalization|run_mysql.sh"
  "Aggregate_Maintenance_triggers /mysql|run_mysql.sh"
  "vertical_partition_scan|run_mysql_small.sh"
  "vertical_partition_scan|run_mysql_big.sh"
  "vertical_partition_point|run_mysql_small.sh"
  "vertical_partition_point|run_mysql_big.sh"
)
DUCKDB_RUNS=(
  "covering_index|run_duckdb.sh"
  "clustered_nonclustered_noIndex/point|run_duckdb.sh"
  "clustered_nonclustered_noIndex/range|run_duckdb.sh"
  "fraction_scan_win/multipoint|run_duckdb.sh"
  "fraction_scan_win/range|run_duckdb.sh"
  "correlated_subquery|run_duckdb.sh"
  "unneeded_distinct_eliminate|run_duckdb.sh"
  "retrieve_needed_columns|run_duckdb.sh"
  "denormalization|run_duckdb.sh"
  "vertical_partition_scan|run_duckdb_small.sh|$DUCKDB_DIR/generated1"
  "vertical_partition_scan|run_duckdb_big.sh|$DUCKDB_DIR/generated2"
  "vertical_partition_point|run_duckdb_small.sh|$DUCKDB_DIR/generated1"
  "vertical_partition_point|run_duckdb_big.sh|$DUCKDB_DIR/generated2"
)

run_list() {
  local sys=$1; shift
  local item dir script arg log rc
  for item in "$@"; do
    IFS='|' read -r dir script arg <<< "$item"
    [[ -n "$FILTER" && "$dir" != *"$FILTER"* ]] && continue
    log="$LOG_DIR/${sys}_$(echo "$dir" | tr ' /' '__')_${script%.sh}.log"
    ( cd "$S/$dir" && rm -rf results && timeout "$TIMEOUT" bash "$script" ${arg:+"$arg"} ) > "$log" 2>&1
    rc=$?
    printf '%-7s %-40s %-22s exit %s\n' "$sys" "$dir" "$script" "$rc"
    if [[ $rc -ne 0 ]]; then
      grep -iE 'error|failed|not exist|unknown' "$log" | grep -v 'Using a password' | head -3 | sed 's/^/          /'
    fi
    if compgen -G "$S/$dir/results/*.csv" > /dev/null; then
      awk -F, 'FNR>1 && $3>1 {s[$2]+=$5; n[$2]++} END {for (k in s) printf "          %-34s %.4f s\n", k, s[k]/n[k]}' "$S/$dir"/results/*.csv | sort
    fi
  done
}

PYTHON_RUNS=(
  "index_on_small_table|update/mysql/small_2process.py|mysql_index_small_update_2process.csv"
  "index_on_small_table|update/mysql/big_10process.py|mysql_index_small_update_10process.csv"
  "index_on_small_table|search/mysql/small_2process.py|mysql_index_small_search_2process.csv"
  "index_on_small_table|search/mysql/big_10process.py|mysql_index_small_search_10process.csv"
  "bulk_loading_data|mysql/run_path_direct_small.py|"
  "bulk_loading_data|mysql/run_batch_small.py|"
  "bulk_loading_data|mysql/run_path_direct_big.py|"
  "bulk_loading_data|mysql/run_batch_big.py|"
  "bulk_loading_data|duckdb/path.py|"
  "bulk_loading_data|duckdb/batch.py|"
)

run_python() {
  local item dir script csv log rc root; root="$(cd "$S/.." && pwd)"
  for item in "${PYTHON_RUNS[@]}"; do
    IFS='|' read -r dir script csv <<< "$item"
    [[ -n "$FILTER" && "$dir/$script" != *"$FILTER"* ]] && continue
    log="$LOG_DIR/python_$(echo "$dir/$script" | tr ' /' '__').log"
    [[ -n "$csv" ]] && rm -f "$root/results/$csv"
    # the DuckDB bulk scripts read BULK_LINEITEM; use the small file unless set
    ( cd "$S/$dir/$(dirname "$script")" && BULK_LINEITEM=${BULK_LINEITEM:-${BULK_LINEITEM_SMALL:-}} \
        timeout "$TIMEOUT" python -u "$(basename "$script")" ) > "$log" 2>&1
    rc=$?
    printf '%-7s %-40s %-28s exit %s\n' python "$dir" "$script" "$rc"
    [[ $rc -ne 0 ]] && grep -iE 'error|traceback' "$log" | head -3 | sed 's/^/          /'
    if [[ -n "$csv" && -f "$root/results/$csv" ]]; then
      awk -F, 'FNR>1 {s[$2]+=$5; n[$2]++} END {for (k in s) printf "          %-34s %.4f s\n", k, s[k]/n[k]}' "$root/results/$csv" | sort
    else
      grep -E '^Results for|Response Times|Real Time' "$log" | head -6 | cut -c1-160 | sed 's/^/          /'
    fi
  done
}

[[ $WHICH == all || $WHICH == mysql ]] && run_list mysql "${MYSQL_RUNS[@]}"
[[ $WHICH == all || $WHICH == duckdb ]] && run_list duckdb "${DUCKDB_RUNS[@]}"
[[ $WHICH == all || $WHICH == python ]] && run_python
