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
