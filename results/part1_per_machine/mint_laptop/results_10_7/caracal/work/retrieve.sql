-- label: All Columns
-- native: scan lineitem *
SELECT * FROM lineitem;
-- label: Needed Columns
-- native: scan lineitem l_orderkey,l_partkey,l_suppkey,l_shipdate,l_commitdate
SELECT l_orderkey, l_partkey, l_suppkey, l_shipdate, l_commitdate FROM lineitem;
