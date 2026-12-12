#!/usr/bin/env bash
# Start MySQL in the container (initializes the data folder on first use, root without password).
B=/root/dbt/mysql-9.7.4/bin
[[ -d /root/dbt/data/mysql974 ]] || $B/mysqld --defaults-file=/root/dbt/my.cnf --initialize-insecure
# a killed mysqld stays a zombie here (PID 1 is sleep, which never reaps), so its socket lock file
# names a "running" pid and the next start aborts: remove it when no live mysqld exists
ps -eo stat,comm | grep -q "^[^Z]* *mysqld$" || rm -f /root/dbt/mysql.sock.lock /root/dbt/mysql.sock
nohup $B/mysqld --defaults-file=/root/dbt/my.cnf > /dev/null 2>&1 < /dev/null &
for i in $(seq 60); do $B/mysqladmin --defaults-file=/root/dbt/my.cnf ping > /dev/null 2>&1 && { echo up; exit 0; }; sleep 1; done
echo "MySQL did not start, see /root/dbt/data/mysql974.err"; exit 1
