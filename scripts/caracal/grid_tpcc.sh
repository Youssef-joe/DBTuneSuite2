#!/usr/bin/env bash
# TPC-C grid: Caracal (built-in TPC-C) vs PostgreSQL 16 + BenchBase, same machine.
# Env: CWS / PWS = warehouse lists for Caracal / PostgreSQL (CREPS=0 skips Caracal).
# Output: ~/caracal/results/grid_tpcc_<stamp>.csv
#   system,warehouses,isolation,terminals,rep,tps,goodput,avg_lat_us,p95_lat_us,retries
set -u
R=$HOME/caracal/results; stamp=$(date +%Y%m%d_%H%M); csv=$R/grid_tpcc_$stamp.csv; L=$R/gridtpcc_$stamp; mkdir -p $L
echo "system,warehouses,isolation,terminals,rep,tps,goodput,avg_lat_us,p95_lat_us,retries" > $csv
CREPS=${CREPS:-10}; PREPS=${PREPS:-3}; PT=${PT:-60}; CWS=${CWS:-1 2 4}; PWS=${PWS:-1 2 4}

# Caracal: 8 worker threads, 31 epochs x 10000 txns = 300K txns, -Xmem1536M (needs 2304 huge pages).
for w in $CWS; do for r in $(seq 1 $CREPS); do
  log=$L/caracal_w${w}_r$r.log
  timeout 300 ~/caracal/run-caracal.sh $log -w tpcc -Xcpu8 -Xmem1536M -XEpochQueueLength256K \
     -XTpccWarehouses$w -XEpochSize10000 -XNrEpoch31 >/dev/null 2>&1
  pkill -9 -f "[r]elease/db -c"
  tps=$(grep -oE "Throughput [0-9]+" $log | awk '{print $2}')
  echo "caracal,$w,SERIALIZABLE,8,$r,${tps:-NA},${tps:-NA},NA,NA,0" >> $csv
done; done

# PostgreSQL + BenchBase. Fresh load per (warehouses, isolation); 15 s warm-up per terminal count.
for w in $PWS; do for iso in TRANSACTION_SERIALIZABLE TRANSACTION_READ_COMMITTED; do
  dropdb --if-exists tpcc_w$w
  ~/caracal/bb_tpcc.sh $w 1 1 load $L/pg_w${w}_load $iso > /dev/null
  psql -q -d tpcc_w$w -c "VACUUM ANALYZE"
  for t in 2 8 10; do
    ~/caracal/bb_tpcc.sh $w $t 15 run $L/warm > /dev/null $iso
    for r in $(seq 1 $PREPS); do
      out=$L/pg_w${w}_${iso#TRANSACTION_}_t${t}_r$r
      ~/caracal/bb_tpcc.sh $w $t $PT run $out $iso > /dev/null
      python3 - "$out" "$w" "${iso#TRANSACTION_}" "$t" "$r" >> $csv <<'PY'
import glob, json, re, sys
out, w, iso, t, r = sys.argv[1:]
try:
    d = json.load(open(sorted(glob.glob(out + "/*.summary.json"))[-1]))
    lat = d["Latency Distribution"]
    log = open(glob.glob(out + "/bb_*.log")[0]).read()
    sec = log.split("Rejected Transactions (Server Retry)")[1].split("Rejected Transactions (Retry Different)")[0]
    retries = sum(int(x) for x in re.findall(r"\[\s*(\d+)\]", sec))
    print("postgres,%s,%s,%s,%s,%.1f,%.1f,%d,%d,%d" % (w, iso, t, r, d["Throughput (requests/second)"],
          d["Goodput (requests/second)"], lat["Average Latency (microseconds)"],
          lat["95th Percentile Latency (microseconds)"], retries))
except Exception as e:
    print("postgres,%s,%s,%s,%s,NA,NA,NA,NA,NA" % (w, iso, t, r))
PY
    done
  done
done; done
echo "DONE $(date)" > $L/done.txt
