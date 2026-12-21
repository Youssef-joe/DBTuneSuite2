#!/usr/bin/env bash
# Build the image dbtune-all and create the container "dbtune-all" (on the Mac).
# Needs: image dbtune-linux, the MySQL 9.7.4 Linux tarball unpacked in $MYSQL_DIR, felis with native mode in $FELIS_SRC.
set -e
HERE=$(cd "$(dirname "$0")" && pwd); CTX=${CTX:-$HOME/dbtune-all}
MYSQL_DIR=${MYSQL_DIR:-$CTX/mysql-9.7.4}; FELIS_SRC=${FELIS_SRC:-$HOME/Desktop/projects/caracal/felis}
mkdir -p $CTX; cp $HERE/Dockerfile $HERE/my.cnf $CTX/; cp $FELIS_SRC/benchmark/dbtune/dbtune.cc $FELIS_SRC/SConstruct $HERE/../../caracal/container/felis-ignore-mbind.patch $CTX/
[[ -d $CTX/mysql-9.7.4 ]] || cp -a $MYSQL_DIR $CTX/mysql-9.7.4
docker build -t dbtune-all $CTX
REPO=$(cd $HERE/../../.. && pwd)
docker rm -f dbtune-all 2>/dev/null || true
docker run -d --name dbtune-all --privileged --shm-size=2g \
  -v $REPO:/root/dbt/DBTuneSuite2 -v dbtune-data:/root/dbt/data -v $HOME/dbt2data:/mac:ro \
  dbtune-all sleep infinity
docker exec dbtune-all bash /root/dbt/DBTuneSuite2/scripts/dbt2/container/setup.sh
