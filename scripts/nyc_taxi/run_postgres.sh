#!/bin/bash
# NYC Taxi Q1-Q4 on PostgreSQL. Usage: run_postgres.sh <E>   (database taxi_E)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; E=${1:-7}; OUT=postgres_taxi_10_$E.csv
q() { bash "$SCRIPT_DIR/../base_postgres.sh" taxi_$E "$2" "$1" "$OUT"; }
q Q1 "SELECT vendor_name, count(*) FROM trips GROUP BY vendor_name;"
q Q2 "SELECT passenger_count, avg(total_amount) FROM trips GROUP BY passenger_count;"
q Q3 "SELECT passenger_count, extract(year FROM pickup_datetime) AS y, count(*) FROM trips GROUP BY 1, 2;"
q Q4 "SELECT passenger_count, extract(year FROM pickup_datetime) AS y, round(trip_distance) AS d, count(*) AS c FROM trips GROUP BY 1, 2, 3 ORDER BY y, c DESC;"
