-- label: Q1 full data
-- native: tpchq1 lineitem
SELECT l_returnflag, l_linestatus, count(*) FROM lineitem WHERE l_shipdate <= '1998-08-03' GROUP BY 1, 2;
-- label: Q1 10pct sample
-- native: tpchq1 li10
SELECT l_returnflag, l_linestatus, count(*) FROM li10 WHERE l_shipdate <= '1998-08-03' GROUP BY 1, 2;
-- label: Q1 1pct sample
-- native: tpchq1 li1
SELECT l_returnflag, l_linestatus, count(*) FROM li1 WHERE l_shipdate <= '1998-08-03' GROUP BY 1, 2;
-- label: 6-way join full data
-- native: sixway lineitem orders customer
SELECT 1;
-- label: 6-way join 10pct sample
-- native: sixway li10 ord10 cu10
SELECT 1;
-- label: 6-way join 1pct sample
-- native: sixway li1 ord1 cu1
SELECT 1;
