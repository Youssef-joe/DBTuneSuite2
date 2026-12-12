# Environment for DBTuneSuite2 Part I runs on the Mint laptop (i5-1035G1, 8 threads, 7.6 GB, Linux Mint).
# PostgreSQL 16 from the distribution (local socket, peer auth), MySQL 9.7.4 and DuckDB 2.0.1 user-level in ~/dbt.
unset AI_AGENT CLAUDECODE   # DuckDB 2.0.1 switches to "agent mode" output when AI_AGENT is set
export PATH=$HOME/dbt/bin:$HOME/dbt/mysql-9.7.4/bin:$HOME/dbt/venv/bin:$PATH
export LD_LIBRARY_PATH=$HOME/dbt/lib    # libaio for mysqld
export PGHOST=/var/run/postgresql PGPORT=5432 PGUSER=$USER PSQL_BIN=/usr/bin/psql
export DUCKDB_DIR=$HOME/dbt/duckdb DUCKDB_BIN=$HOME/dbt/bin/duckdb
export MYSQL_BIN=$HOME/dbt/mysql-9.7.4/bin/mysql MYSQL_SOCKET=$HOME/dbt/mysql/mysql.sock MYSQL_HOST=localhost \
  MYSQL_PORT=3307 MYSQL_USER=root MYSQL_PASSWORD=pwd
export MYSQL="$MYSQL_BIN --defaults-file=$HOME/dbt/mysql/my.cnf"

# run_all_systems.sh settings
export DATA5=$HOME/dbt/mdata5 DATA7=$HOME/dbt/mdata7 OUT=$HOME/dbt/mint_results
export EVICT_DIRS=$HOME/dbt   # MySQL and DuckDB files too (PostgreSQL files are not readable by us)
export HUGE_CMD="sudo -n /usr/sbin/sysctl -w vm.nr_hugepages=" HUGE_PAGES=2816 CARACAL_MEM=3G
export CARACAL_CONTROLLER=$HOME/caracal/start-controller.sh FELIS=$HOME/caracal/felis L_HOME=$HOME/l
export MYSQL_START=$HOME/dbt/mysql/start.sh MYSQL_STOP=$HOME/dbt/mysql/stop.sh
