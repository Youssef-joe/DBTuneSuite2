#!/usr/bin/env bash
# Cost of durability: Caracal with an input log vs PostgreSQL with synchronous_commit on/off.
# Same machine, same workloads and settings as grid_ycsb.sh / grid_tpcc_caracal.sh / grid_tpcc.sh.
#
# Caracal modes (input-log branch of felis):
#   none   = no log (as in Part III)
#   nosync = -XInputLogPath<f> -XNoSyncInputLog: each epoch's inputs are written, not fsynced
#   sync   = -XInputLogPath<f>: each epoch's inputs are written and fdatasync()ed before the epoch runs
# PostgreSQL modes: synchronous_commit = off | on (wal_sync_method = fdatasync).
# Modes alternate within each repetition so drift affects them equally.
#
# Phase 1 (huge pages reserved): Caracal YCSB and TPC-C. Phase 2 (huge pages released): PostgreSQL.
# Output: ~/caracal/results/grid_inputlog_<stamp>.csv
#   system,workload,size,skew,clients,mode,rep,tps,goodput,log_bytes,log_us,sync_us
set -u
R=$HOME/caracal/results; stamp=$(date +%Y%m%d_%H%M); csv=$R/grid_inputlog_$stamp.csv; L=$R/gridil_$stamp
mkdir -p $L; D=$HOME/caracal/inputlog/data; mkdir -p $D
echo "system,workload,size,skew,clients,mode,rep,tps,goodput,log_bytes,log_us,sync_us" > $csv
CREPS=${CREPS:-10}; PREPS=${PREPS:-5}; PT=${PT:-30}; TREPS=${TREPS:-3}; TT=${TT:-60}
{ date; uname -r; lscpu | grep "Model name"; grep HugePages_Total /proc/meminfo; psql --version;
  findmnt -no SOURCE,FSTYPE,OPTIONS --target $D; cd ~/caracal/felis && git log -1 --oneline && git diff --stat; } > $L/env.txt 2>&1

cmode() { case $1 in none) echo "";; nosync) echo "-XInputLogPath$D/caracal.ilog -XNoSyncInputLog";; sync) echo "-XInputLogPath$D/caracal.ilog";; esac; }
crun() {  # crun LOG MODE ARGS...  -> prints "tps,log_bytes,log_us,sync_us"
  local log=$1 mode=$2; shift 2
  rm -f $D/caracal.ilog; sync
  timeout 300 ~/caracal/run-caracal.sh $log "$@" $(cmode $mode) >/dev/null 2>&1
  pkill -9 -f "[r]elease/db -c"
  local tps=$(grep -oE "Throughput [0-9]+" $log | awk '{print $2}')
  local il=$(grep -oE "Input log [0-9]+ bytes, [0-9]+ us total, [0-9]+ us in fdatasync" $log | awk '{print $3","$5","$8}')
  echo "${tps:-NA},${il:-0,0,0}"
}

# ---- Phase 1: Caracal (needs 2816 huge pages) ----
sudo -n /usr/sbin/sysctl -w vm.nr_hugepages=2816 >/dev/null
grep HugePages_Total /proc/meminfo >> $L/env.txt
~/caracal/start-controller.sh; sleep 8

Y="-w ycsb -Xcpu8 -Xmem512M -XEpochQueueLength256K -XEpochSize10000 -XNrEpoch31"
for n in 1000 10000; do for s in 0 90; do
  crun $L/c_ycsb_${n}_s${s}_warm.log none $Y -XYcsbTableSize$n -XYcsbSkewFactor$s >/dev/null
  for r in $(seq 1 $CREPS); do for m in none nosync sync; do
    out=$(crun $L/c_ycsb_${n}_s${s}_${m}_r$r.log $m $Y -XYcsbTableSize$n -XYcsbSkewFactor$s)
    IFS=, read tps b u sy <<< "$out"
    echo "caracal,ycsb,$n,$s,8,$m,$r,$tps,$tps,$b,$u,$sy" >> $csv
  done; done
done; done

T="-w tpcc -Xcpu8 -Xmem1792M -XEpochQueueLength256K -XEpochSize10000 -XNrEpoch21"
for w in 1 2 4 8; do
  crun $L/c_tpcc_w${w}_warm.log none $T -XTpccWarehouses$w >/dev/null
  for r in $(seq 1 $CREPS); do for m in none nosync sync; do
    out=$(crun $L/c_tpcc_w${w}_${m}_r$r.log $m $T -XTpccWarehouses$w)
    IFS=, read tps b u sy <<< "$out"
    echo "caracal,tpcc,$w,NA,8,$m,$r,$tps,$tps,$b,$u,$sy" >> $csv
  done; done
done
pkill -f "assembly.dest/out.jar"
echo "PHASE1 DONE $(date)" >> $L/env.txt

# ---- Phase 2: PostgreSQL (huge pages released) ----
sudo -n /usr/sbin/sysctl -w vm.nr_hugepages=0 >/dev/null
for n in 1000 10000; do for s in 0 90; do for c in 2 8 10; do
  f=~/caracal/pg/rmw10_${n}_s$s.sql; j=$(( c < 4 ? c : 4 ))
  psql -q -d caracal_cmp -c "VACUUM ycsb_$n"
  PGOPTIONS="-c synchronous_commit=off" pgbench -n -c $c -j $j -T 10 --max-tries=10 -f $f caracal_cmp >/dev/null 2>&1
  for r in $(seq 1 $PREPS); do for m in off on; do
    out=$L/pg_ycsb_${n}_s${s}_c${c}_${m}_r$r.txt
    PGOPTIONS="-c synchronous_commit=$m" pgbench -n -c $c -j $j -T $PT --max-tries=10 -f $f caracal_cmp > $out 2>&1
    tps=$(grep -oP "^tps = \K[0-9.]+" $out)
    echo "postgres,ycsb,$n,$s,$c,$m,$r,${tps:-NA},${tps:-NA},NA,NA,NA" >> $csv
  done; done
done; done; done

for w in 1 2 4 8; do
  dropdb --if-exists tpcc_w$w
  ~/caracal/bb_tpcc.sh $w 1 1 load $L/pg_tpcc_w${w}_load > /dev/null
  psql -q -d tpcc_w$w -c "VACUUM ANALYZE"
  ~/caracal/bb_tpcc.sh $w 8 15 run $L/warm > /dev/null
  for r in $(seq 1 $TREPS); do for m in off on; do
    out=$L/pg_tpcc_w${w}_${m}_r$r
    SC=$m ~/caracal/bb_tpcc.sh $w 8 $TT run $out > /dev/null
    python3 - "$out" "$w" "$m" "$r" >> $csv <<'PY'
import glob, json, sys
out, w, m, r = sys.argv[1:]
try:
    d = json.load(open(sorted(glob.glob(out + "/*.summary.json"))[-1]))
    print("postgres,tpcc,%s,NA,8,%s,%s,%.1f,%.1f,NA,NA,NA" % (w, m, r, d["Throughput (requests/second)"], d["Goodput (requests/second)"]))
except Exception:
    print("postgres,tpcc,%s,NA,8,%s,%s,NA,NA,NA,NA,NA" % (w, m, r))
PY
  done; done
done
echo "DONE $(date)" >> $L/env.txt
