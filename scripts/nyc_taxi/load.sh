#!/usr/bin/env bash
# Load taxi_10_E.csv into PostgreSQL, MySQL and DuckDB as table "trips" in database taxi_E.
# Usage: load.sh <data_dir> <E> [systems...]    (systems default: postgres mysql duckdb)
# Uses the machine environment of scripts/dbt2 (PSQL_BIN, PGHOST..., MYSQL, DUCKDB_BIN, DUCKDB_DIR).
set -euo pipefail
D=$(cd "$1" && pwd); E=$2; shift 2
F=$D/taxi_10_$E.csv; DB=taxi_$E
COLS="trip_id BIGINT PRIMARY KEY, vendor_name VARCHAR(3), pickup_datetime TIMESTAMP, dropoff_datetime TIMESTAMP,
  passenger_count INT, trip_distance DOUBLE PRECISION, payment_type VARCHAR(10), fare_amount DOUBLE PRECISION,
  tip_amount DOUBLE PRECISION, total_amount DOUBLE PRECISION"
for s in ${@:-postgres mysql duckdb}; do case $s in
postgres)
  P="${PSQL_BIN:-psql} -X -q -v ON_ERROR_STOP=1"
  $P -d postgres -c "DROP DATABASE IF EXISTS $DB;" -c "CREATE DATABASE $DB;"
  $P -d $DB -c "CREATE TABLE trips ($COLS);"
  $P -d $DB -c "\\copy trips FROM '$F' WITH (FORMAT csv, HEADER true)" -c "ANALYZE trips;"
  echo "postgres $DB.trips: $($P -At -d $DB -c 'SELECT count(*) FROM trips')";;
mysql)
  M="${MYSQL:-mysql}"
  $M -e "DROP DATABASE IF EXISTS $DB; CREATE DATABASE $DB;"
  $M $DB -e "CREATE TABLE trips (${COLS//DOUBLE PRECISION/DOUBLE}) ENGINE=InnoDB;"
  $M $DB -e "LOAD DATA LOCAL INFILE '$F' INTO TABLE trips FIELDS TERMINATED BY ',' IGNORE 1 LINES; ANALYZE TABLE trips;" > /dev/null
  echo "mysql $DB.trips: $($M -N $DB -e 'SELECT count(*) FROM trips')";;
duckdb)
  K="${DUCKDB_BIN:-duckdb}"; mkdir -p "$DUCKDB_DIR"; rm -f "$DUCKDB_DIR/$DB"
  $K "$DUCKDB_DIR/$DB" -c "CREATE TABLE trips ($COLS); COPY trips FROM '$F' (HEADER true);"
  echo "duckdb $DB.trips: $($K -noheader -list "$DUCKDB_DIR/$DB" -c 'SELECT count(*) FROM trips')";;
esac; done
