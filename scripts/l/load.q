/ Loaders for the first paper's tables in L (q). Column types follow the SQL DDL of scripts/dbt2:
/ INT -> I (J where 10^7 keys need it), DECIMAL -> F, DATE -> D, short codes and names that are
/ filtered on -> S (symbol), free text -> * (string).
/ Attributes stand in for indexes: `s# (sorted) on a column the table is sorted by is the analogue
/ of a clustered index; `g# (grouped: a hash map from value to row positions) of a non-clustered one.

loadCsv:{[types;f] (types;enlist ",") 0: hsym `$f}
loadTbl:{[types;names;f] flip names!(types;"|") 0: hsym `$f}

/ clustered_nonclustered_noIndex: sorted on ssnum, grouped on ssnumpermuted1, nothing on ssnumpermuted2
loadSsnum:{[f]
  t:loadCsv["III*IIII";f];
  t:`ssnum xasc `ssnum`ssnumpermuted1`ssnumpermuted2`name`lat`longitude`hundreds1`hundreds2 xcol t;
  `employee_ssnum set update `s#ssnum, `g#ssnumpermuted1 from t; count employee_ssnum}

/ fraction_scan_win/range: a copy sorted on hundreds2 (`s#) vs a scan on longitude
loadEmployee:{[f]
  t:`ssnum`name`lat`longitude`hundreds1`hundreds2 xcol loadCsv["I*IIII";f];
  `employee set t;
  `employee_h2 set update `s#hundreds2 from `hundreds2 xasc t; count employee}

/ fraction_scan_win/multipoint: grouped (`g#) on the *1 columns, nothing on the *2 columns
loadScanwin:{[f]
  t:loadCsv["IIIIIIII";f];
  `scanwin_multipoint set update `g#onepercent1,`g#fivepercent1,`g#tenpercent1,`g#twentypercent1 from t;
  count scanwin_multipoint}

liNames:`l_orderkey`l_partkey`l_suppkey`l_linenumber`l_quantity`l_extendedprice`l_discount`l_tax`l_returnflag`l_linestatus`l_shipdate`l_commitdate`l_receiptdate`l_shipinstruct`l_shipmode`l_comment
loadLineitem:{[f] `lineitem set loadTbl["IIIIFFFFSSDDDSS*";liNames;f]; count lineitem}

loadTpchSmall:{[d]
  `region set loadTbl["IS*";`r_regionkey`r_name`r_comment;d,"/region.tbl"];
  `nation set loadTbl["ISI*";`n_nationkey`n_name`n_regionkey`n_comment;d,"/nation.tbl"];
  `supplier set loadTbl["IS*I*F*";`s_suppkey`s_name`s_address`s_nationkey`s_phone`s_acctbal`s_comment;d,"/supplier.tbl"];
  count supplier}

/ supplier key -> region name, through nation and region (keyed tables, left joins)
suppRegion:{[]
  n:(select n_nationkey, n_regionkey from nation) lj `n_regionkey xkey select n_regionkey:r_regionkey, r_name from region;
  `l_suppkey xkey select l_suppkey:s_suppkey, r_name from supplier lj `s_nationkey xkey select s_nationkey:n_nationkey, r_name from n}

normalizedEurope:{[] select from (lineitem lj suppRegion[]) where r_name=`EUROPE}
makeDenormalized:{[] t:lineitem lj suppRegion[]; `lineitemdenormalized set (@[cols t;where `r_name=cols t;:;`r_region]) xcol t; count lineitemdenormalized}

loadStudentTechdept:{[fe;ft]
  `employee set `ssnum`name`dept`salary`numfriends xcol loadCsv["ISSFI";fe];
  `techdept set `dept`manager`location xcol loadCsv["SS*";ft];
  count employee}

/ vertical partitioning: id is the primary key in the SQL systems; here the tables are sorted on id (`s#)
loadAccount:{[f;f1;f2]
  `account set update `s#id from `id xasc `id`balance`homeaddress xcol loadCsv["I**";f];
  `account1 set update `s#id from `id xasc `id`balance xcol loadCsv["I*";f1];
  `account2 set update `s#id from `id xasc `id`homeaddress xcol loadCsv["I*";f2];
  count account}

/ NYC Taxi (scripts/nyc_taxi): one month of 2009 yellow-cab trips; no attributes (the queries scan everything)
loadTaxi:{[f]
  `trips set `trip_id`vendor_name`pickup_datetime`dropoff_datetime`passenger_count`trip_distance`payment_type`fare_amount`tip_amount`total_amount xcol loadCsv["JSPPIFSFFF";f];
  count trips}
