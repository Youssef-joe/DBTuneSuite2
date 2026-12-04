#!/usr/bin/env bash
# YCSB-style contention grid: Caracal vs PostgreSQL 16 on the same machine.
# Output: ~/caracal/results/grid_ycsb_<stamp>.csv  (system,table_rows,skew,clients,rep,tps,failed,lat_ms)
set -u
R=$HOME/caracal/results; stamp=$(date +%Y%m%d_%H%M); csv=$R/grid_ycsb_$stamp.csv; L=$R/grid_$stamp; mkdir -p $L
echo "system,table_rows,skew,clients,rep,tps,failed,lat_ms" > $csv
CREPS=${CREPS:-10}; PREPS=${PREPS:-5}; PT=${PT:-30}
{ date; uname -r; lscpu | grep "Model name"; grep HugePages_Total /proc/meminfo; psql --version; } > $L/env.txt

# Caracal: 8 worker threads (minimum), 31 epochs x 10000 txns = 300K txns per run.
for n in 1000 10000; do for s in 0 90; do for r in $(seq 1 $CREPS); do
  log=$L/caracal_${n}_s${s}_r$r.log
  ~/caracal/run-caracal.sh $log -w ycsb -Xcpu8 -Xmem512M -XEpochQueueLength256K \
     -XEpochSize10000 -XNrEpoch31 -XYcsbTableSize$n -XYcsbSkewFactor$s >/dev/null 2>&1
  tps=$(grep -oE "Throughput [0-9]+" $log | awk '{print $2}')
  echo "caracal,$n,$s,8,$r,${tps:-NA},0,NA" >> $csv
done; done; done

# PostgreSQL: synchronous_commit=off (Caracal has no WAL/fsync), retries on deadlock.
export PGOPTIONS="-c synchronous_commit=off"
for n in 1000 10000; do for s in 0 90; do for c in 2 8 10; do
  f=~/caracal/pg/rmw10_${n}_s$s.sql
  psql -q -d caracal_cmp -c "VACUUM ycsb_$n"
  pgbench -n -c $c -j $(( c < 4 ? c : 4 )) -T 10 --max-tries=10 -f $f caracal_cmp > /dev/null 2>&1   # warm-up
  for r in $(seq 1 $PREPS); do
    out=$L/pg_${n}_s${s}_c${c}_r$r.txt
    pgbench -n -c $c -j $(( c < 4 ? c : 4 )) -T $PT --max-tries=10 -f $f caracal_cmp > $out 2>&1
    tps=$(grep -oP "^tps = \K[0-9.]+" $out); fl=$(grep -oP "number of failed transactions: \K[0-9]+" $out)
    lat=$(grep -oP "latency average = \K[0-9.]+" $out)
    echo "postgres,$n,$s,$c,$r,${tps:-NA},${fl:-NA},${lat:-NA}" >> $csv
  done
done; done; done
echo "DONE $(date)" >> $L/env.txt
