#!/usr/bin/env bash
# Caracal TPC-C, W = 1/2/4/8, identical settings for all W (needs 2816 huge pages = 5.5 GB):
# 8 worker threads, -Xmem1792M, 21 epochs x 10000 = 200K txns; 1 discarded warm-up run per W, then 10 reps.
# Output: ~/caracal/results/grid_tpcc_caracal_<stamp>.csv  (same columns as grid_tpcc.sh)
set -u
R=$HOME/caracal/results; stamp=$(date +%Y%m%d_%H%M); csv=$R/grid_tpcc_caracal_$stamp.csv; L=$R/gridtpccc_$stamp; mkdir -p $L
echo "system,warehouses,isolation,terminals,rep,tps,goodput,avg_lat_us,p95_lat_us,retries" > $csv
A="-w tpcc -Xcpu8 -Xmem1792M -XEpochQueueLength256K -XEpochSize10000 -XNrEpoch21"
for w in 1 2 4 8; do for r in $(seq 0 ${CREPS:-10}); do
  log=$L/caracal_w${w}_r$r.log
  timeout 300 ~/caracal/run-caracal.sh $log $A -XTpccWarehouses$w >/dev/null 2>&1
  pkill -9 -f "[r]elease/db -c"
  tps=$(grep -oE "Throughput [0-9]+" $log | awk '{print $2}')
  [ $r -eq 0 ] && continue   # warm-up
  echo "caracal,$w,SERIALIZABLE,8,$r,${tps:-NA},${tps:-NA},NA,NA,0" >> $csv
done; done
echo "DONE $(date)" > $L/done.txt
