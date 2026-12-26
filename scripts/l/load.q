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

/ ---- experiments of the lecture notes with only historical results (scripts/historical/hist.py; data from its "gen" step,
/ CSV files without a header). L has no transactions to choose between, so only the query experiments are here.
loadNoHdr:{[types;names;f] flip names!(types;",") 0: hsym `$f}

/ views [slides 172-173]: employee sorted on ssnum (`s#, the primary key), techdept keyed on dept
loadViews:{[fe;ft]
  `employee set update `s#ssnum from `ssnum xasc loadNoHdr["I*SI";`ssnum`name`dept`salary;fe];
  `techdept set 1!loadNoHdr["SS*";`dept`manager`location;ft];
  value "techlocation::select ssnum, dept, location from employee ij techdept";  / a q view (top level)
  count employee}

/ superlinearity [201-206]: split sales into successful and unsuccessful sales
loadSales:{[fs;fi;fc;fst]
  `sales set loadNoHdr["IIIIII";`id`itemid`customerid`storeid`amount`quantity;fs];
  `item set loadNoHdr[enlist "I";enlist `itemid;fi];
  `customer set loadNoHdr[enlist "I";enlist `customerid;fc];
  `store set loadNoHdr[enlist "I";enlist `storeid;fst];
  count sales}
splitIn:{[] ok:(sales[`itemid] in item`itemid) & (sales[`customerid] in customer`customerid) & sales[`storeid] in store`storeid;
  `successfulsales set sales where ok; `unsuccessfulsales set sales where not ok; count successfulsales}
splitLj:{[] t:((sales lj 1!update i:1b from item) lj 1!update c:1b from customer) lj 1!update s:1b from store;  / q reads right to left
  ok:t[`i] & t[`c] & t`s;
  `successfulsales set sales where ok; `unsuccessfulsales set sales where not ok; count successfulsales}

/ the same splits with both results saved to files in directory d; f=1b also forces the files to disk (fsync, through coreutils' sync FILE)
splitDisk:{[g;d;f] g[]; (hsym `$d,"/successfulsales") set successfulsales; (hsym `$d,"/unsuccessfulsales") set unsuccessfulsales;
  if[f; system "sync ",d,"/successfulsales ",d,"/unsuccessfulsales"]; count successfulsales}

/ materialized views [260-263]: vendor totals on the join or in a table kept as a materialized view
loadMv:{[fo;fi]
  `orders set loadNoHdr["IIIIS";`ordernum`itemnum`quantity`storeid`vendor;fo];
  `item set 1!loadNoHdr["IF";`itemnum`price;fi];
  `vo set vq[]; count orders}
vq:{[] select amount:sum quantity*price by vendor from orders lj item}
insMv:{[r] `orders insert r; p:item[r 1]`price; update amount:amount+r[2]*p from `vo where vendor=r 4;}

/ approximation [266-271]: TPC-H Q1 and the 6-way join on lineitem or on 1% / 10% samples propagated to orders and customer
loadApprox:{[d]
  loadTpchSmall[d]; loadLineitem[d,"/lineitem.tbl"];
  `orders set loadTbl["IISFDSSI*";`o_orderkey`o_custkey`o_orderstatus`o_totalprice`o_orderdate`o_orderpriority`o_clerk`o_shippriority`o_comment;d,"/orders.tbl"];
  `customer set loadTbl["I**I*FS*";`c_custkey`c_name`c_address`c_nationkey`c_phone`c_acctbal`c_mktsegment`c_comment;d,"/customer.tbl"];
  {[m;p] (`$"li",p) set select from lineitem where 0=l_orderkey mod m;
         (`$"ord",p) set o:select from orders where 0=o_orderkey mod m;
         (`$"cu",p) set select from customer where c_custkey in o`o_custkey}'[100 10;("1";"10")];
  count lineitem}
q1:{[li] select sum_qty:sum l_quantity, sum_base_price:sum l_extendedprice, sum_disc_price:sum l_extendedprice*1-l_discount,
  sum_charge:sum l_extendedprice*(1-l_discount)*1+l_tax, avg_qty:avg l_quantity, avg_price:avg l_extendedprice,
  avg_disc:avg l_discount, count_order:count i by l_returnflag, l_linestatus from li where l_shipdate<=1998.08.03}
sixway:{[li;ord;cu]
  n:select n_nationkey, n_name from nation where n_regionkey in exec r_regionkey from region where r_name=`AFRICA;
  s:`l_suppkey xkey select l_suppkey:s_suppkey, s_nationkey from supplier where s_nationkey in n`n_nationkey;
  o:`l_orderkey xkey select l_orderkey:o_orderkey, o_custkey from ord where o_orderdate within 1993.01.01 1993.12.31;
  c:`o_custkey xkey select o_custkey:c_custkey, c_nationkey from cu;
  t:select l_orderkey, l_suppkey, rev:l_extendedprice*1-l_discount from li where l_orderkey in (0!o)`l_orderkey, l_suppkey in (0!s)`l_suppkey;
  t:select from ((t lj o) lj s) lj c where c_nationkey=s_nationkey;
  `revenue xdesc select revenue:avg rev by n_name from t lj `s_nationkey xkey select s_nationkey:n_nationkey, n_name from n}
