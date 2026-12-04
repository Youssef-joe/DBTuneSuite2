#!/usr/bin/env bash
# Load Caracal-identical key sets (500K txns each) and write pgbench scripts. Usage: pg_keys_setup.sh
set -e
cd ~/caracal/pg
for n in 1000 10000; do
  for s in 0 90; do
    t=txn_keys_${n}_s$s
    psql -q -d caracal_cmp -c "DROP TABLE IF EXISTS $t; CREATE TABLE $t (id int PRIMARY KEY, keys int[] NOT NULL);"
    python3 ~/caracal/gen_keys.py $n $(python3 -c "print($s/100)") 500000 $((n + s)) | psql -q -d caracal_cmp -c "\copy $t FROM STDIN"
    psql -q -d caracal_cmp -c "VACUUM ANALYZE $t"
    cat > rmw10_${n}_s$s.sql <<SQL
\set id random(1, 500000)
UPDATE ycsb_$n SET v = v + 1 WHERE k = ANY ((SELECT keys FROM $t WHERE id = :id));
SQL
  done
done
psql -d caracal_cmp -Atc "select 'rows', count(*) from txn_keys_1000_s90" \
  -c "select 'top keys 1e3 s90', string_agg(k||':'||c, ' ') from (select k, count(*) c from txn_keys_1000_s90, unnest(keys) k group by k order by c desc limit 5) x" \
  -c "select 'top keys 1e3 s0', string_agg(k||':'||c, ' ') from (select k, count(*) c from txn_keys_1000_s0, unnest(keys) k group by k order by c desc limit 5) x" \
  -c "select 'keys%8=0 in 1e3', count(*) from txn_keys_1000_s90, unnest(keys) k where k % 8 = 0"
psql -d caracal_cmp -c "EXPLAIN UPDATE ycsb_1000 SET v = v + 1 WHERE k = ANY ((SELECT keys FROM txn_keys_1000_s90 WHERE id = 7))"
