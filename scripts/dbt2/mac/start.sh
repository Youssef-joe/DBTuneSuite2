#!/bin/bash
# Start the DBTuneSuite2 MySQL 9.7.4 (port 3307, socket /Users/mac/dbt2data/mysql/mysql.sock); stop with stop.sh
/Users/mac/dbt2data/mysql_dl/mysql-9.7.4-macos15-x86_64/bin/mysqld --defaults-file=/Users/mac/dbt2data/mysql/my.cnf > /dev/null 2>&1 &
for i in $(seq 30); do /Users/mac/dbt2data/mysql_dl/mysql-9.7.4-macos15-x86_64/bin/mysqladmin --defaults-file=/Users/mac/dbt2data/mysql/my.cnf ping >/dev/null 2>&1 && { echo up; exit 0; }; sleep 1; done; echo "did not start, see /Users/mac/dbt2data/mysql/mysqld.err"; exit 1
