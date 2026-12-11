#!/usr/bin/env bash
# Experiments that do not fit in the Mint laptop's memory, in the Linux container on the Mac.
# Usage: run_container.sh <E> <data_dir> <out_tag> <experiment ...>
set -u; export USER=${USER:-root} FELIS_IGNORE_MBIND=1
E=$1; D=$2; T=$3; shift 3; EXPS="$*"
S=/root/dbt/DBTuneSuite2/scripts
sysctl -w vm.nr_hugepages=6144 >/dev/null; grep HugePages_Total /proc/meminfo
/root/caracal/start-controller.sh; sleep 10
cd $S/caracal/sql && MEM=${MEM:-9G} bash run_caracal_sql.sh $E $D /root/dbt/data/cres_$T $EXPS
pkill -f out.jar; echo CARACAL DONE
sysctl -w vm.nr_hugepages=0 >/dev/null
pkill -f "[l]_l64 -p 5001"; sleep 1
(cd /root/l && nohup ./l_l64 -p 5001 -s 8 -q > /root/l/server.log 2>&1 < /dev/null &); sleep 2
LEXPS=$(echo $EXPS | sed 's/\bmultipoint_[a-z]*//g')
cd $S/l && python3 run_l.py $E $D /root/dbt/data/lres_$T $LEXPS
pkill -f "[l]_l64 -p 5001"; echo L DONE
