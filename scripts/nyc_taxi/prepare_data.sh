#!/usr/bin/env bash
# NYC Taxi benchmark data: historical trip records from NYC TLC (yellow cabs, January 2009).
# Downloads the month's parquet file (470 MB, 14,092,413 trips) once and writes the first 10^5 and
# 10^7 trips, in file order, as CSV with a trip_id key. Every system loads these same CSVs.
#
# Usage: prepare_data.sh <data_dir>        (needs duckdb on PATH or DUCKDB_BIN)
# Output: data_dir/taxi_10_5.csv, data_dir/taxi_10_7.csv
# Columns: trip_id, vendor_name, pickup_datetime, dropoff_datetime, passenger_count, trip_distance,
#          payment_type, fare_amount, tip_amount, total_amount
set -euo pipefail
D=$1; mkdir -p "$D/raw"; D=$(cd "$D" && pwd)
DUCKDB=${DUCKDB_BIN:-duckdb}
SRC=https://d37ci6vzurychx.cloudfront.net/trip-data/yellow_tripdata_2009-01.parquet
P=$D/raw/yellow_tripdata_2009-01.parquet
[[ -s $P ]] || curl -sf -o "$P" "$SRC"
for E in 5 7; do
  N=$((10**E))
  "$DUCKDB" -c "SET threads=${THREADS:-2}; SET preserve_insertion_order=true;
    COPY (SELECT row_number() OVER () AS trip_id, vendor_name,
                 CAST(Trip_Pickup_DateTime AS TIMESTAMP) AS pickup_datetime,
                 CAST(Trip_Dropoff_DateTime AS TIMESTAMP) AS dropoff_datetime,
                 Passenger_Count AS passenger_count, Trip_Distance AS trip_distance,
                 upper(Payment_Type) AS payment_type, Fare_Amt AS fare_amount, Tip_Amt AS tip_amount,
                 Total_Amt AS total_amount
          FROM (SELECT * FROM read_parquet('$P') LIMIT $N))
    TO '$D/taxi_10_$E.csv' (HEADER true, DELIMITER ',', TIMESTAMPFORMAT '%Y-%m-%d %H:%M:%S');"
  echo "taxi_10_$E.csv: $(($(wc -l < "$D/taxi_10_$E.csv") - 1)) rows"
done
