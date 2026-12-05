#!/usr/bin/env bash
# Vertical partitioning, scan queries, DuckDB (big table). Same queries as run_mysql_big.sh.
# (The earlier file here was a copy of vertical_partition_point/run_duckdb_big.sh.)
# Usage: bash run_duckdb_big.sh [duckdb_db_file]   (default: $DUCKDB_DIR/generated2)
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DB_PATH="${1:-${DUCKDB_DIR:-.}/generated2}"
csv="duckdb_big_vp_scan.csv"
cd "$SCRIPT_DIR"
bash ../base_duckdb.sh "$DB_PATH" "SELECT * FROM account;" "without_vp_all_fields" "$csv"
bash ../base_duckdb.sh "$DB_PATH" "SELECT id, balance FROM account;" "without_vp_partial_fields" "$csv"
bash ../base_duckdb.sh "$DB_PATH" "SELECT account1.id, balance, homeaddress FROM account1, account2 WHERE account1.id = account2.id;" "with_vp_all_fields" "$csv"
bash ../base_duckdb.sh "$DB_PATH" "SELECT id, balance FROM account1;" "with_vp_partial_fields" "$csv"
