#!/usr/bin/env bash
# Run once inside a new container: start PostgreSQL with a superuser role for root, copy the Mac's
# CSVs (mounted read-only at /mac) into the data volume.
set -e
service postgresql start
su postgres -c "psql -tc \"SELECT 1 FROM pg_roles WHERE rolname='root'\" | grep -q 1 || createuser -s root"
mkdir -p /root/dbt/data
# always copy into the folders: an interrupted copy would otherwise leave one half full
mkdir -p /root/dbt/data/mdata5 /root/dbt/data/mdata7
cp -a /mac/data/. /root/dbt/data/mdata5/
cp -a /mac/data_10_7/. /root/dbt/data/mdata7/
du -sh /root/dbt/data/mdata5 /root/dbt/data/mdata7
