#!/usr/bin/env bash
# The query experiments of hist.py on Caracal (native plans) and L, at 10^5 and 10^7.
# Writes the data files with hist.py's "gen" step (the same data the SQL systems load) into $OUT/hist_data.
# Usage: run_caracal_l.sh <machine env file>   Results: $OUT/historical/results_10_<E>/{caracal,l}/
set -u
source "$1"
H=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); S=$(cd $H/.. && pwd)
export TPCH5=${TPCH5:-$DATA5/tpch_small} TPCH7=${TPCH7:-$DATA7/tpch_big}
export HIST_DATA=$OUT/hist_data; mkdir -p $HIST_DATA
hp_total() { awk '/HugePages_Total/{print $2}' /proc/meminfo; }
say() { echo "=== $* ($(date '+%F %T'))"; }

for E in 5 7; do
  [[ $E == 5 ]] && D=$DATA5 || D=$DATA7
  R=$OUT/historical/results_10_$E
  say "10^$E: data"
  python3 $H/hist.py $E $R gen
  if [[ ${SKIP_CARACAL:-0} != 1 ]]; then
    say "10^$E: Caracal"
    # free and defragment memory first: after the SQL runs the page cache can leave too few 2 MB pages
    sync; python3 $H/squeeze_cache.py; sleep 2
    for i in 1 2 3 4 5 6; do ${HUGE_CMD}$HUGE_PAGES > /dev/null 2>&1; (( $(hp_total) >= HUGE_PAGES )) && break; sync; sleep 5; done
    echo "huge pages: $(hp_total)"
    pkill -f "[a]ssembly.dest/out.jar"; sleep 1; $CARACAL_CONTROLLER > /dev/null 2>&1
    for i in $(seq 60); do (echo > /dev/tcp/127.0.0.1/3148) 2>/dev/null && break; sleep 1; done; sleep 2
    (cd $S/caracal/sql && NATIVE=1 MEM=$CARACAL_MEM TIMEOUT=7200 bash run_caracal_sql.sh $E $D $R/caracal hviews hmatview
     DBTUNE_ENGINES=none NATIVE=1 MEM=$CARACAL_MEM TIMEOUT=7200 bash run_caracal_sql.sh $E $D $R/caracal happrox)
    grep -h "native\|abort\|exit" $R/caracal/*.log | grep -v "^\s*$" | head -30
    pkill -f "[a]ssembly.dest/out.jar"; ${HUGE_CMD}0 > /dev/null 2>&1
  fi
  [[ ${SKIP_L:-0} == 1 ]] && continue
  say "10^$E: L"
  mkdir -p $R/l
  (cd $L_HOME && nohup ./l_l64 -p 5001 -s 8 -q > $R/l/l_server.log 2>&1 < /dev/null &); sleep 2
  (cd $S/l && python3 run_l.py $E $D $R/l hviews hsuperlin hmatview happrox) 2>&1 | tail -40
  pkill -f "[l]_l64 -p 5001"; sleep 1
done
say "CARACAL AND L DONE"
