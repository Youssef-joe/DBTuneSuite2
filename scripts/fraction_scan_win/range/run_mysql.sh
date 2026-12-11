#!/bin/bash
# Benchmark: Fraction scan window on MySQL (big dataset, range)
# Output goes into a CSV file via base_mysql.sh with labels.
#
# Threshold computation is the same as in the small script, but run against
# the big employees dataset.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

database_name="employees_index"  # change if needed
output_csv="$SCRIPT_DIR/../../results/mysql_big_fraction_scan_win_range.csv"  # change if needed

mkdir -p "$(dirname "$output_csv")"
echo "dbms,label,iteration,execution_time,response_time" > "$output_csv"

MYSQL_USER="${MYSQL_USER:-username}"    # should match base_mysql.sh
MYSQL_PASSWORD="${MYSQL_PASSWORD:-}"
MYSQL_HOST="${MYSQL_HOST:-localhost}"
MYSQL_PORT="${MYSQL_PORT:-3306}"
# DBTuneSuite2: connection settings from the environment (same variables as base_mysql.sh); a socket,
# when MYSQL_SOCKET is set, is used instead of host and port, and an empty password is not passed.
MYSQL_CONN=(-u "$MYSQL_USER")
[[ -n "$MYSQL_PASSWORD" ]] && MYSQL_CONN+=(-p"$MYSQL_PASSWORD")
if [[ -n "${MYSQL_SOCKET:-}" ]]; then MYSQL_CONN+=(-S "$MYSQL_SOCKET"); else MYSQL_CONN+=(-h "$MYSQL_HOST" -P "$MYSQL_PORT"); fi

max_value=$("${MYSQL_BIN:-mysql}" "${MYSQL_CONN[@]}" -N -D "$database_name" \
  -e "SELECT COALESCE(MAX(hundreds2), 0) FROM employee;" | tail -n 1)

if [[ -z "$max_value" || "$max_value" -le 100 ]]; then
  echo "Error: invalid max(hundreds2) value: $max_value"
  exit 1
fi

range=$((max_value - 100))

echo "Using thresholds (big, MySQL) as percentages: 1,5,10,20,40"

for pct in 1 5 10 20 40; do
  X=$((range * pct / 100 + 100))
  label_suffix="${pct}pct"
  bash "$SCRIPT_DIR/../../base_mysql.sh" \
    "$database_name" \
    "SELECT * FROM employee WHERE hundreds2 < ${X};" \
    "non-clustered_${label_suffix}" \
    "$(basename "$output_csv")"

  bash "$SCRIPT_DIR/../../base_mysql.sh" \
    "$database_name" \
    "SELECT * FROM employee WHERE longitude < ${X};" \
    "noindex_${label_suffix}" \
    "$(basename "$output_csv")"
done

echo "MySQL fraction-scan window (big, range) benchmark finished. Results saved to: $output_csv"
