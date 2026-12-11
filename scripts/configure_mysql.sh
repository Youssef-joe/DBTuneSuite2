#!/bin/bash
TIMEFORMAT='%R %U %S'
MYSQL_USER="${MYSQL_USER:-root}"
MYSQL_PASSWORD="${MYSQL_PASSWORD-pwd}"
MYSQL_HOST="${MYSQL_HOST:-localhost}"
MYSQL_PORT="${MYSQL_PORT:-3306}"
# DBTuneSuite2: connection settings from the environment (same variables as base_mysql.sh); a socket,
# when MYSQL_SOCKET is set, is used instead of host and port, and an empty password is not passed.
MYSQL_CONN=(-u "$MYSQL_USER")
[[ -n "$MYSQL_PASSWORD" ]] && MYSQL_CONN+=(-p"$MYSQL_PASSWORD")
if [[ -n "${MYSQL_SOCKET:-}" ]]; then MYSQL_CONN+=(-S "$MYSQL_SOCKET"); else MYSQL_CONN+=(-h "$MYSQL_HOST" -P "$MYSQL_PORT"); fi
MYSQL_DATABASE="$1"
QUERY="$2"
# MySQL has no DROP INDEX IF EXISTS / CREATE INDEX IF NOT EXISTS (MariaDB does).
# Rewrite them into equivalent conditional statements so the same scripts run on MySQL.
# DROP INDEX IF EXISTS without ON <table> finds the table itself. SET GLOBAL of the MEMORY-table
# size limits is also applied to the current session, since ALTER TABLE ... ENGINE=MEMORY uses it.
QUERY=$(printf '%s' "$QUERY" | perl -0pe '
  s{DROP\s+INDEX\s+IF\s+EXISTS\s+(\w+)\s+ON\s+(\w+)\s*;?}{SET \@s = IF((SELECT COUNT(*) FROM information_schema.statistics WHERE table_schema = DATABASE() AND table_name = "$2" AND index_name = "$1") > 0, "DROP INDEX $1 ON $2", "DO 0"); PREPARE st FROM \@s; EXECUTE st; DEALLOCATE PREPARE st;}gi;
  s{DROP\s+INDEX\s+IF\s+EXISTS\s+(\w+)\s*;}{SET \@t = NULL; SELECT MIN(table_name) INTO \@t FROM information_schema.statistics WHERE table_schema = DATABASE() AND index_name = "$1"; SET \@s = IF(\@t IS NULL, "DO 0", CONCAT("DROP INDEX $1 ON ", \@t)); PREPARE st FROM \@s; EXECUTE st; DEALLOCATE PREPARE st;}gi;
  s{SET\s+GLOBAL\s+(max_heap_table_size|tmp_table_size)\s*=\s*(\d+)\s*;}{SET GLOBAL $1 = $2; SET SESSION $1 = $2;}gi;
  s{CREATE\s+(UNIQUE\s+)?INDEX\s+IF\s+NOT\s+EXISTS\s+(\w+)\s+ON\s+(\w+)\s*(\([^)]*\))(\s+USING\s+\w+)?\s*;?}{SET \@s = IF((SELECT COUNT(*) FROM information_schema.statistics WHERE table_schema = DATABASE() AND table_name = "$3" AND index_name = "$2") = 0, "CREATE $1INDEX $2 ON $3$4$5", "DO 0"); PREPARE st FROM \@s; EXECUTE st; DEALLOCATE PREPARE st;}gi;
')
echo "MYSQL QUERY STARTED"
       "${MYSQL_BIN:-/data/aa10733/mysql/bin/mysql}" \
      "${MYSQL_CONN[@]}" "$MYSQL_DATABASE" -e "$QUERY"

      if [ $? -ne 0 ]; then
        echo "Error: Connection to MySQL server failed."
        echo "MySQL Error Details:"
        exit 1
     fi
echo "MYSQL QUERY DONE"
