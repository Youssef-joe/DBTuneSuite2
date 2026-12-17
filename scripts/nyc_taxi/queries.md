# NYC Taxi queries

The four queries of the widely used "billion taxi rides" benchmark (Mark Litwintschik), on one month of
2009 yellow-cab trips. The 2009 files have no cab type (yellow/green), so Q1 groups by vendor instead.
The data is one month, so the year in Q3 and Q4 has a single value; the grouping work is unchanged.

| | Query |
|---|---|
| Q1 | `SELECT vendor_name, count(*) FROM trips GROUP BY vendor_name` |
| Q2 | `SELECT passenger_count, avg(total_amount) FROM trips GROUP BY passenger_count` |
| Q3 | `SELECT passenger_count, year(pickup_datetime), count(*) FROM trips GROUP BY 1, 2` |
| Q4 | `SELECT passenger_count, year(pickup_datetime), round(trip_distance), count(*) FROM trips GROUP BY 1, 2, 3 ORDER BY 2, 4 DESC` |

Year is written per dialect: `extract(year FROM ...)` (PostgreSQL, DuckDB), `YEAR(...)` (MySQL),
`strftime('%Y', ...)` (SQLite inside SQL-Caracal), `pickup_datetime.year` (L).
