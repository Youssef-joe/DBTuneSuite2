# Environment inside the container (root). Source before run_all_systems.sh.
unset AI_AGENT CLAUDECODE
export USER=root FELIS_IGNORE_MBIND=1   # the Docker VM has no mbind
export PATH=/root/dbt/mysql-9.7.4/bin:$PATH
export PGHOST=/var/run/postgresql PGPORT=5432 PGUSER=root PSQL_BIN=/usr/bin/psql
export DUCKDB_DIR=/root/dbt/data/duckdb DUCKDB_BIN=/usr/local/bin/duckdb
export MYSQL_BIN=/root/dbt/mysql-9.7.4/bin/mysql MYSQL_SOCKET=/root/dbt/mysql.sock MYSQL_HOST=localhost \
  MYSQL_PORT=3307 MYSQL_USER=root MYSQL_PASSWORD=
export MYSQL="$MYSQL_BIN --defaults-file=/root/dbt/my.cnf"
mkdir -p $DUCKDB_DIR

# run_all_systems.sh settings
export DATA5=/root/dbt/data/mdata5 DATA7=/root/dbt/data/mdata7 OUT=/root/dbt/data/container_results
export HUGE_CMD="sysctl -w vm.nr_hugepages=" HUGE_PAGES=6144 CARACAL_MEM=9G
export CARACAL_CONTROLLER=/root/caracal/start-controller.sh FELIS=/root/caracal/felis L_HOME=/root/l
export MYSQL_START=/root/dbt/DBTuneSuite2/scripts/dbt2/container/mysql_start.sh
export MYSQL_STOP="/root/dbt/mysql-9.7.4/bin/mysqladmin --defaults-file=/root/dbt/my.cnf shutdown"
