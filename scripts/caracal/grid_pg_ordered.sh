#!/usr/bin/env bash
# PostgreSQL "tuned" variant: one statement that locks the 10 rows in key order (CTE ... ORDER BY k FOR UPDATE),
# then updates them. Same round trips as the naive script, so only the lock order differs.
# Same key sets, clients, reps and settings as grid_ycsb.sh. Output: ~/caracal/results/grid_pgord_<stamp>.csv
set -u
R=$HOME/caracal/results; stamp=$(date +%Y%m%d_%H%M); csv=$R/grid_pgord_$stamp.csv; L=$R/gridord_$stamp; mkdir -p $L
echo "system,table_rows,skew,clients,rep,tps,failed,lat_ms,retried" > $csv
PREPS=${PREPS:-5}; PT=${PT:-30}
for n in 1000 10000; do for s in 0 90; do
  cat > ~/caracal/pg/rmw10ord_${n}_s$s.sql <<SQL
\set id random(1, 500000)
WITH l AS MATERIALIZED (SELECT k FROM ycsb_$n WHERE k = ANY ((SELECT keys FROM txn_keys_${n}_s$s WHERE id = :id)::int[]) ORDER BY k FOR UPDATE) UPDATE ycsb_$n y SET v = y.v + 1 FROM l WHERE y.k = l.k;
SQL
done; done
export PGOPTIONS="-c synchronous_commit=off"
for n in 1000 10000; do for s in 0 90; do for c in 2 8 10; do
  f=~/caracal/pg/rmw10ord_${n}_s$s.sql
  psql -q -d caracal_cmp -c "VACUUM ycsb_$n"
  pgbench -n -c $c -j $(( c < 4 ? c : 4 )) -T 10 --max-tries=10 -f $f caracal_cmp > /dev/null 2>&1
  for r in $(seq 1 $PREPS); do
    out=$L/pgord_${n}_s${s}_c${c}_r$r.txt
    pgbench -n -c $c -j $(( c < 4 ? c : 4 )) -T $PT --max-tries=10 -f $f caracal_cmp > $out 2>&1
    tps=$(grep -oP "^tps = \K[0-9.]+" $out); fl=$(grep -oP "number of failed transactions: \K[0-9]+" $out)
    lat=$(grep -oP "latency average = \K[0-9.]+" $out); rt=$(grep -oP "transactions retried: \K[0-9]+" $out)
    echo "postgres_ordered,$n,$s,$c,$r,${tps:-NA},${fl:-NA},${lat:-NA},${rt:-0}" >> $csv
  done
done; done; done
echo "DONE $(date)" > $L/done.txt
