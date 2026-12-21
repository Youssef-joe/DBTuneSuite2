#!/usr/bin/env bash
# Alternatives for systems that lack a feature (Shasha, 2026-12-21):
#   correlated: Caracal native "deptmax correlated" (the subquery as written, a nested loop) and
#               L's per-row subquery (each), next to their existing derived-table plans;
#   vpscan:     the partitioned schema's join with all columns, Caracal native "vpjoin" and L ij.
# Caracal also runs the SQL front end, only as a row-count check for the native plans.
# SKIP_CARACAL=1 runs only L.
# Usage: rerun_alternatives.sh <machine env file>   (needs DATA5 DATA7 OUT HUGE_CMD HUGE_PAGES
#        CARACAL_MEM CARACAL_CONTROLLER FELIS L_HOME from it); results in $OUT/alternatives.
set -u
source "$1"
S=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)   # scripts/
A=$OUT/alternatives; mkdir -p $A
hp_total() { awk '/HugePages_Total/{print $2}' /proc/meminfo; }
say() { echo "=== $* ($(date '+%F %T'))"; }

if [[ ${SKIP_CARACAL:-0} != 1 ]]; then
for i in 1 2 3 4 5 6; do ${HUGE_CMD}$HUGE_PAGES > /dev/null 2>&1; (( $(hp_total) >= HUGE_PAGES )) && break; sync; sleep 5; done
echo "huge pages: $(hp_total)"
for E in 5 7; do
  [[ $E == 5 ]] && D=$DATA5 VPE=5 || D=$DATA7 VPE=6
  say "10^$E: Caracal"
  pkill -f "[a]ssembly.dest/out.jar"; sleep 1; $CARACAL_CONTROLLER > /dev/null 2>&1
  for i in $(seq 60); do (echo > /dev/tcp/127.0.0.1/3148) 2>/dev/null && break; sleep 1; done; sleep 2
  (cd $S/caracal/sql && NATIVE=1 MEM=$CARACAL_MEM TIMEOUT=7200 bash run_caracal_sql.sh $E $D $A/results_10_$E/caracal correlated
   NATIVE=1 MEM=$CARACAL_MEM TIMEOUT=7200 bash run_caracal_sql.sh $VPE $D $A/results_10_$E/caracal vpscan)
  grep -h "native" $A/results_10_$E/caracal/*.log
done
pkill -f "[a]ssembly.dest/out.jar"; ${HUGE_CMD}0 > /dev/null 2>&1
fi

for E in 5 7; do
  [[ $E == 5 ]] && D=$DATA5 VPE=5 || D=$DATA7 VPE=6
  say "10^$E: L"
  mkdir -p $A/results_10_$E/l
  (cd $L_HOME && nohup ./l_l64 -p 5001 -s 8 -q > $A/results_10_$E/l/l_server.log 2>&1 < /dev/null &); sleep 2
  (cd $S/l && python3 run_l.py $E $D $A/results_10_$E/l correlated && python3 run_l.py $VPE $D $A/results_10_$E/l vpscan) 2>&1 | tail -20
  pkill -f "[l]_l64 -p 5001"; sleep 1
done
say "ALTERNATIVES DONE"
