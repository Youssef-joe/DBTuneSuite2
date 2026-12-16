#!/bin/bash
# Loop with cursor, PostgreSQL. Every version returns all rows of employee to the client
# except the last, which keeps the fetched rows inside the server (the first runs' version, kept for comparison).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

database_name="employee_big"                             # change if needed
output_csv_name="postgres_big_cursor.csv"  # change if needed

# Plain query
bash "${SCRIPT_DIR}/../base_postgres.sh" \
  "$database_name" \
  "SELECT * FROM employee;" \
  "Without cursor" \
  "$output_csv_name"

# Cursor loop in a set-returning function: rows sent to the client, as above
bash "${SCRIPT_DIR}/../base_postgres.sh" \
  "$database_name" \
  "SELECT * FROM fetch_employee_rows();" \
  "With cursor" \
  "$output_csv_name"

# Cursor loop in a procedure: rows stay in the server (not comparable; earlier runs)
bash "${SCRIPT_DIR}/../base_postgres.sh" \
  "$database_name" \
  "CALL fetch_employee();" \
  "With cursor (rows kept in server)" \
  "$output_csv_name"
