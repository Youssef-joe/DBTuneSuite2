#!/usr/bin/env bash
# Create YCSB-like tables (k int PK, v bigint, 100-byte pad) and the pgbench scripts.
set -e
createdb caracal_cmp 2>/dev/null || true
mkdir -p ~/caracal/pg
for n in 1000 10000; do
  psql -q -d caracal_cmp <<SQL
DROP TABLE IF EXISTS ycsb_$n;
CREATE TABLE ycsb_$n (k int PRIMARY KEY, v bigint NOT NULL DEFAULT 0, pad char(100) NOT NULL DEFAULT 'x');
INSERT INTO ycsb_$n(k) SELECT g FROM generate_series(0, $n - 1) g;
VACUUM ANALYZE ycsb_$n;
SQL
  f=~/caracal/pg/rmw10_uniform_$n.sql; : > $f
  for i in $(seq 1 10); do echo "\\set k$i random(0, $((n-1)))" >> $f; done
  echo "UPDATE ycsb_$n SET v = v + 1 WHERE k IN (:k1, :k2, :k3, :k4, :k5, :k6, :k7, :k8, :k9, :k10);" >> $f
done
psql -d caracal_cmp -Atc "select count(*) from ycsb_1000" -c "select count(*) from ycsb_10000" -c "show shared_buffers" -c "show max_connections"
