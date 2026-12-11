# Environment for DBTuneSuite2 Part I runs on this Mac (10^5 rows)
unset AI_AGENT   # duckdb 2.0.1 switches to "agent mode" output when AI_AGENT is set
export PATH=/usr/local/opt/postgresql@16/bin:$PATH
export PGHOST=localhost PGPORT=5432 PGUSER=mac PSQL_BIN=/usr/local/opt/postgresql@16/bin/psql
export DUCKDB_DIR=$HOME/dbt2data/duckdb DUCKDB_BIN=/usr/local/bin/duckdb
export TRIGGER_INPUT=$HOME/dbt2data/data/triggers_input.csv SMALLTABLE_DATA_DIR=$HOME/dbt2data/data
export BULK_LINEITEM_SMALL=$HOME/dbt2data/data/tpch_small/lineitem.tbl BULK_LINEITEM_BIG=$HOME/dbt2data/data/tpch_big/lineitem.tbl
export DUCKDB_BULK_DB=$HOME/dbt2data/duckdb/bulk_lineitem
# MySQL (Homebrew, socket, root without password) -- currently cannot start, see report
export MYSQL_BIN=/usr/local/bin/mysql MYSQL_SOCKET=/tmp/mysql.sock MYSQL_USER=root MYSQL_PASSWORD=
unset CLAUDECODE  # same: Claude Code sets it
