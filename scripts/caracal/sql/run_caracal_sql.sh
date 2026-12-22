#!/usr/bin/env bash
# The first paper's query experiments on Caracal, through the SQL front end (felis workload "dbtune").
# Each experiment is one run of release/db: load the tables it needs from the CSV files, run each
# query 11 times, append "caracal,label,iteration,execution_time,response_time" to a CSV.
#
# NATIVE=1 also runs each query's "-- native:" plan (felis -XDbtuneNative) and writes it as caracal_native.
#
# Usage: run_caracal_sql.sh <E> <data_dir> <out_dir> [experiment ...]
#   E         5 (10^5 rows, "small") or 7 (10^7 rows, "big")
#   data_dir  CSV files written by the first paper's generators (scripts/dbt2/load_mysql_duckdb.sh
#             layout): employeesindex_10_E.csv (employees_index.py, in data_dir/index/),
#             employeesindex_10_E.csv (employees_ssnum.py, in data_dir/ssnum/), scanwin_multipoint_10_E.csv,
#             employees/students/techdept_uniform_10_4.csv, account*_10_E.csv, tpch_small|tpch_big/*.tbl
#   Experiments: clustered scanrange multipoint retrieve denorm distinct correlated vpscan vppoint (default: all),
#                taxi (NYC Taxi Q1-Q4, data_dir/taxi_10_E.csv from scripts/nyc_taxi/prepare_data.sh; not in the default)
# Needs: felis built with the dbtune workload (branch sql-frontend), the controller running
#        (~/caracal/start-controller.sh) and huge pages reserved.
set -uo pipefail
E=$1; D=$(cd "$2" && pwd); O=$3; shift 3
mkdir -p "$O/work"; O=$(cd "$O" && pwd); W=$O/work
FELIS=${FELIS:-$HOME/caracal/felis}
CPU=${CPU:-8}; MEM=${MEM:-4G}; RUNS=${RUNS:-11}
# DBTUNE_ENGINES: which front ends run each query: sqlite (dbms caracal), duckdb (caracal_duckdb),
# auto (caracal_auto: key lookups through SQLite, the rest through DuckDB). duckdb and auto need a
# felis built with DUCKDB_DIR.
export DBTUNE_ENGINES=${DBTUNE_ENGINES:-sqlite}
# NATIVE=1: also time each query's "-- native:" plan (hand-written C++ over Caracal, no SQL layer)
NATIVE_OPT=; [[ ${NATIVE:-0} == 1 ]] && NATIVE_OPT=-XDbtuneNative
S=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)   # scripts/
EXPS=${@:-clustered scanrange multipoint retrieve denorm distinct correlated vpscan vppoint}
[[ $E == 5 ]] && TPCH=tpch_small || TPCH=tpch_big
[[ $E == 5 ]] && VPDB=generated1 || VPDB=generated2

EMP_COLS="ssnum:INT,name:TEXT,lat:INT,longitude:INT,hundreds1:INT,hundreds2:INT"
SSN_COLS="ssnum:INT,ssnumpermuted1:INT,ssnumpermuted2:INT,name:TEXT,lat:INT,longitude:INT,hundreds1:INT,hundreds2:INT"
SW_COLS="onepercent1:INT,onepercent2:INT,fivepercent1:INT,fivepercent2:INT,tenpercent1:INT,tenpercent2:INT,twentypercent1:INT,twentypercent2:INT"
LI_COLS="l_orderkey:INT,l_partkey:INT,l_suppkey:INT,l_linenumber:INT,l_quantity:REAL,l_extendedprice:REAL,l_discount:REAL,l_tax:REAL,l_returnflag:TEXT,l_linestatus:TEXT,l_shipdate:TEXT,l_commitdate:TEXT,l_receiptdate:TEXT,l_shipinstruct:TEXT,l_shipmode:TEXT,l_comment:TEXT"
T=$D/$TPCH

run() { # run <name> : spec $W/<name>.spec, queries $W/<name>.sql -> $O/caracal_<name>_10_E.csv
  local n=$1; local out=$O/caracal_${n}_10_$E.csv log=$O/caracal_${n}_10_$E.log
  rm -f "$out"
  ( cd "$FELIS" && ulimit -l unlimited && timeout ${TIMEOUT:-7200} ./release/db -c 127.0.0.1:3148 -n host1 -XMaxNodeLimit1 \
      -w dbtune -Xcpu$CPU -Xmem$MEM -XEpochQueueLength256K -XEpochSize10000 -XNrEpoch2 -XDbtuneSpec$W/$n.spec -XDbtuneQueries$W/$n.sql -XDbtuneOut$out -XDbtuneRuns$RUNS $NATIVE_OPT ) \
    > "$log" 2>&1 < /dev/null
  local rc=$?
  printf '%-12s exit %s  ' "$n" "$rc"; grep -oE "dbtune: (loaded|derived) [^ ]+ \([0-9]+ rows\) in [0-9.]+ s" "$log" | tr '\n' ' '; echo
  [[ -f $out ]] && awk -F, 'NR>1 && $3>1 {k=$1" "$2; s[k]+=$5; n[k]++} END {for (k in s) printf "    %-42s %.4f s\n", k, s[k]/n[k]}' "$out" | sort
  grep -E "SQL error|abort|Cannot|failed" "$log" | head -3
}

for x in $EXPS; do case $x in
clustered)  # clustered_nonclustered_noIndex point + range: primary key on ssnum vs no index
  echo "TABLE|employee_ssnum|$D/ssnum/employeesindex_10_$E.csv|,|1|ssnum|$SSN_COLS" > $W/clustered.spec
  cat > $W/clustered.sql <<'Q'
-- label: point_clustered
-- native: point employee_ssnum {v1}
SELECT * FROM employee_ssnum WHERE ssnum = {v1};
-- label: point_noindex
-- native: scan employee_ssnum * ssnumpermuted2 = {v1}
SELECT * FROM employee_ssnum WHERE ssnumpermuted2 = {v1};
-- label: range_clustered
-- native: range employee_ssnum {v1} {v2}
SELECT * FROM employee_ssnum WHERE ssnum BETWEEN {v1} AND {v2};
-- label: range_noindex
-- native: scan employee_ssnum * ssnumpermuted2 between {v1} {v2}
SELECT * FROM employee_ssnum WHERE ssnumpermuted2 BETWEEN {v1} AND {v2};
Q
  run clustered;;
scanrange)  # fraction_scan_win/range: key (hundreds2, row) vs scan on longitude, 1-40% of the rows
  f=$D/index/employeesindex_10_$E.csv
  max=$(awk -F, 'NR>1 && $6>m {m=$6} END {print m+0}' "$f"); range=$((max - 100))
  echo "TABLE|employee|$f|,|1|hundreds2,_rowid|$EMP_COLS" > $W/scanrange.spec
  : > $W/scanrange.sql
  for pct in 1 5 10 20 40; do
    X=$((range * pct / 100 + 100))
    printf -- '-- label: key_%spct\n-- native: keylt employee %s\nSELECT * FROM employee WHERE hundreds2 < %s;\n-- label: noindex_%spct\n-- native: scan employee * longitude < %s\nSELECT * FROM employee WHERE longitude < %s;\n' $pct $X $X $pct $X $X >> $W/scanrange.sql
  done
  run scanrange;;
multipoint)  # fraction_scan_win/multipoint: per keyed column, a table keyed on (column, row) vs a scan;
             # one process per column, so only one copy of the table is in memory at a time
  f=$D/scanwin_multipoint_10_$E.csv
  for c in onepercent fivepercent tenpercent twentypercent; do
    echo "TABLE|sw_$c|$f|,|1|${c}1,_rowid|$SW_COLS" > $W/multipoint_$c.spec; : > $W/multipoint_$c.sql
    case $c in onepercent) p=1;; fivepercent) p=5;; tenpercent) p=10;; twentypercent) p=20;; esac
    for v in 1 2 3 4 5; do
      printf -- '-- label: key_%spct_v%s\n-- native: keyeq sw_%s %s\nSELECT * FROM sw_%s WHERE %s1 = %s;\n-- label: noindex_%spct_v%s\n-- native: scan sw_%s * %s2 = %s\nSELECT * FROM sw_%s WHERE %s2 = %s;\n' $p $v $c $v $c $c $v $p $v $c $c $v $c $c $v >> $W/multipoint_$c.sql
    done
    run multipoint_$c
  done;;
retrieve)  # retrieve_needed_columns on lineitem
  echo "TABLE|lineitem|$T/lineitem.tbl|pipe|0|l_orderkey,l_linenumber|$LI_COLS" > $W/retrieve.spec
  cat > $W/retrieve.sql <<'Q'
-- label: All Columns
-- native: scan lineitem *
SELECT * FROM lineitem;
-- label: Needed Columns
-- native: scan lineitem l_orderkey,l_partkey,l_suppkey,l_shipdate,l_commitdate
SELECT l_orderkey, l_partkey, l_suppkey, l_shipdate, l_commitdate FROM lineitem;
Q
  run retrieve;;
denorm)  # denormalization: 4-way join vs a denormalized lineitem built from that join
  cat > $W/denorm.spec <<S
TABLE|region|$T/region.tbl|pipe|0|r_regionkey|r_regionkey:INT,r_name:TEXT,r_comment:TEXT
TABLE|nation|$T/nation.tbl|pipe|0|n_nationkey|n_nationkey:INT,n_name:TEXT,n_regionkey:INT,n_comment:TEXT
TABLE|supplier|$T/supplier.tbl|pipe|0|s_suppkey|s_suppkey:INT,s_name:TEXT,s_address:TEXT,s_nationkey:INT,s_phone:TEXT,s_acctbal:REAL,s_comment:TEXT
TABLE|lineitem|$T/lineitem.tbl|pipe|0|l_orderkey,l_linenumber|$LI_COLS
DERIVED|lineitemdenormalized|l_orderkey,l_linenumber|$LI_COLS,r_region:TEXT|SELECT L.L_ORDERKEY, L.L_PARTKEY, L.L_SUPPKEY, L.L_LINENUMBER, L.L_QUANTITY, L.L_EXTENDEDPRICE, L.L_DISCOUNT, L.L_TAX, L.L_RETURNFLAG, L.L_LINESTATUS, L.L_SHIPDATE, L.L_COMMITDATE, L.L_RECEIPTDATE, L.L_SHIPINSTRUCT, L.L_SHIPMODE, L.L_COMMENT, R.R_NAME FROM lineitem AS L, supplier AS S, nation AS N, region AS R WHERE L.L_SUPPKEY = S.S_SUPPKEY AND S.S_NATIONKEY = N.N_NATIONKEY AND N.N_REGIONKEY = R.R_REGIONKEY
S
  cat > $W/denorm.sql <<'Q'
-- label: Normalized
-- native: normalized
SELECT L_ORDERKEY, L_PARTKEY, L_SUPPKEY, L_LINENUMBER, L_QUANTITY, L_EXTENDEDPRICE, L_DISCOUNT, L_TAX, L_RETURNFLAG, L_LINESTATUS, L_SHIPDATE, L_COMMITDATE, L_RECEIPTDATE, L_SHIPINSTRUCT, L_SHIPMODE, L_COMMENT, R_NAME FROM lineitem AS L, supplier AS S, nation AS N, region AS R WHERE L.L_SUPPKEY = S.S_SUPPKEY AND S.S_NATIONKEY = N.N_NATIONKEY AND N.N_REGIONKEY = R.R_REGIONKEY AND R.R_NAME = 'EUROPE';
-- label: Denormalized
-- native: scan lineitemdenormalized * r_region = EUROPE
SELECT L_ORDERKEY, L_PARTKEY, L_SUPPKEY, L_LINENUMBER, L_QUANTITY, L_EXTENDEDPRICE, L_DISCOUNT, L_TAX, L_RETURNFLAG, L_LINESTATUS, L_SHIPDATE, L_COMMITDATE, L_RECEIPTDATE, L_SHIPINSTRUCT, L_SHIPMODE, L_COMMENT, R_REGION FROM lineitemdenormalized WHERE R_REGION = 'EUROPE';
Q
  run denorm;;
distinct|correlated)  # student_techdept_small (10^4 employees in the first paper's "small" setting)
  cat > $W/$x.spec <<S
TABLE|employee|$D/employees_uniform_10_4.csv|,|1|_rowid|ssnum:INT,name:TEXT,dept:TEXT,salary:REAL,numfriends:INT
TABLE|techdept|$D/techdept_uniform_10_4.csv|,|1|_rowid|dept:TEXT,manager:TEXT,location:TEXT
S
  if [[ $x == distinct ]]; then cat > $W/$x.sql <<'Q'
-- label: With DISTINCT
-- native: deptjoin distinct
SELECT DISTINCT ssnum FROM employee, techdept WHERE employee.dept = techdept.dept;
-- label: Without DISTINCT
-- native: deptjoin
SELECT ssnum FROM employee, techdept WHERE employee.dept = techdept.dept;
Q
  else cat > $W/$x.sql <<'Q'
-- label: Correlated
-- native: deptmax correlated
SELECT ssnum FROM employee e1 WHERE salary = (SELECT max(salary) FROM employee e2 WHERE e2.dept = e1.dept);
-- label: Join with derived table
-- native: deptmax
SELECT e1.ssnum FROM employee e1 JOIN ( SELECT dept, MAX(salary) AS bigsalary FROM employee GROUP BY dept) e2 ON e1.dept = e2.dept AND e1.salary = e2.bigsalary;
-- label: WITH clause
WITH max_salary_per_dept AS ( SELECT dept, MAX(salary) AS bigsalary FROM employee GROUP BY dept ) SELECT e1.ssnum FROM employee e1 JOIN max_salary_per_dept m ON e1.dept = m.dept AND e1.salary = m.bigsalary;
Q
  fi
  run $x;;
vpscan|vppoint)  # vertical partitioning: account vs account1 + account2
  cat > $W/$x.spec <<S
TABLE|account|$D/account_10_$E.csv|,|1|id|id:INT,balance:TEXT,homeaddress:TEXT
TABLE|account1|$D/account1_10_$E.csv|,|1|id|id:INT,balance:TEXT
TABLE|account2|$D/account2_10_$E.csv|,|1|id|id:INT,homeaddress:TEXT
S
  if [[ $x == vpscan ]]; then cat > $W/$x.sql <<'Q'
-- label: account all columns
-- native: scan account *
SELECT * FROM account;
-- label: account id balance
-- native: scan account id,balance
SELECT id, balance FROM account;
-- label: account1 id balance
-- native: scan account1 id,balance
SELECT id, balance FROM account1;
-- label: account1 join account2 all columns
-- native: vpjoin
SELECT account1.id, balance, homeaddress FROM account1, account2 WHERE account1.id = account2.id;
Q
  else
    : > $W/$x.sql
    for frac in n0 n20 n40 n60 n80 n100; do
      for vp in without_vp with_vp; do
        printf -- '-- label: %s_%s\n-- native: vppoint\n' $vp $frac >> $W/$x.sql; cat "$S/vertical_partition_point/queries/$vp/$frac.txt" >> $W/$x.sql; echo >> $W/$x.sql
      done
    done
  fi
  run $x;;
hviews|hmatview|happrox)  # lecture-notes experiments with only historical results (scripts/historical; data: HIST_DATA)
  H=${HIST_DATA:-$D/hist}
  if [[ $x == hviews ]]; then
    printf 'TABLE|employee|%s|,|0|ssnum|ssnum:INT,name:TEXT,dept:TEXT,salary:INT\nTABLE|techdept|%s|,|0|dept|dept:TEXT,manager:TEXT,location:TEXT\n' \
      $H/employee_$E.csv $H/techdept.csv > $W/$x.spec
    KEYS=$(python3 -c "import random; print(' '.join(map(str, random.Random(101).sample(range(10**$E), 100))))")
    { echo "-- label: View (join)"; echo "-- native: viewjoin"
      for k in $KEYS; do echo "SELECT techdept.dept FROM employee, techdept WHERE employee.dept = techdept.dept AND ssnum = $k;"; done
      echo "-- label: Base table"; echo "-- native: viewbase"
      for k in $KEYS; do echo "SELECT dept FROM employee WHERE ssnum = $k;"; done; } > $W/$x.sql
  elif [[ $x == hmatview ]]; then
    printf '%s\n' "TABLE|orders|$H/orders_$E.csv|,|0|ordernum|ordernum:INT,itemnum:INT,quantity:INT,storeid:INT,vendor:TEXT" \
      "TABLE|item|$H/mvitem_$E.csv|,|0|itemnum|itemnum:INT,price:REAL" \
      "DERIVED|vendoroutstanding|vendor|vendor:TEXT,amount:REAL|SELECT vendor, sum(quantity * price) FROM orders, item WHERE orders.itemnum = item.itemnum GROUP BY vendor" > $W/$x.spec
    cat > $W/$x.sql <<'Q'
-- label: Query on the join
-- native: mvjoin
SELECT orders.vendor, sum(orders.quantity * item.price) FROM orders, item WHERE orders.itemnum = item.itemnum GROUP BY orders.vendor;
-- label: Query on the materialized view
-- native: scan vendoroutstanding *
SELECT * FROM vendoroutstanding;
Q
  else
    ORD_COLS="o_orderkey:INT,o_custkey:INT,o_orderstatus:TEXT,o_totalprice:REAL,o_orderdate:TEXT,o_orderpriority:TEXT,o_clerk:TEXT,o_shippriority:INT,o_comment:TEXT"
    CU_COLS="c_custkey:INT,c_name:TEXT,c_address:TEXT,c_nationkey:INT,c_phone:TEXT,c_acctbal:REAL,c_mktsegment:TEXT,c_comment:TEXT"
    { echo "TABLE|region|$T/region.tbl|pipe|0|r_regionkey|r_regionkey:INT,r_name:TEXT,r_comment:TEXT"
      echo "TABLE|nation|$T/nation.tbl|pipe|0|n_nationkey|n_nationkey:INT,n_name:TEXT,n_regionkey:INT,n_comment:TEXT"
      echo "TABLE|supplier|$T/supplier.tbl|pipe|0|s_suppkey|s_suppkey:INT,s_name:TEXT,s_address:TEXT,s_nationkey:INT,s_phone:TEXT,s_acctbal:REAL,s_comment:TEXT"
      echo "TABLE|customer|$T/customer.tbl|pipe|0|c_custkey|$CU_COLS"
      echo "TABLE|orders|$T/orders.tbl|pipe|0|o_orderkey|$ORD_COLS"
      echo "TABLE|lineitem|$T/lineitem.tbl|pipe|0|l_orderkey,l_linenumber|$LI_COLS"
      for p in 1 10; do m=$((100 / p))
        echo "DERIVED|li$p|l_orderkey,l_linenumber|$LI_COLS|SELECT * FROM lineitem WHERE l_orderkey % $m = 0"
        echo "DERIVED|ord$p|o_orderkey|$ORD_COLS|SELECT * FROM orders WHERE o_orderkey % $m = 0"
        echo "DERIVED|cu$p|c_custkey|$CU_COLS|SELECT * FROM customer WHERE c_custkey IN (SELECT o_custkey FROM ord$p)"
      done; } > $W/$x.spec
    : > $W/$x.sql
    for p in 100 10 1; do
      [[ $p == 100 ]] && { li=lineitem; o=orders; c=customer; lab="full data"; } || { li=li$p; o=ord$p; c=cu$p; lab="${p}pct sample"; }
      printf -- '-- label: Q1 %s\n-- native: tpchq1 %s\nSELECT l_returnflag, l_linestatus, count(*) FROM %s WHERE l_shipdate <= '"'"'1998-08-03'"'"' GROUP BY 1, 2;\n' "$lab" $li $li >> $W/$x.sql
    done
    for p in 100 10 1; do
      [[ $p == 100 ]] && { li=lineitem; o=orders; c=customer; lab="full data"; } || { li=li$p; o=ord$p; c=cu$p; lab="${p}pct sample"; }
      printf -- '-- label: 6-way join %s\n-- native: sixway %s %s %s\nSELECT 1;\n' "$lab" $li $o $c >> $W/$x.sql
    done
  fi
  run $x;;
taxi)  # NYC Taxi Q1-Q4 (scripts/nyc_taxi) on data_dir/taxi_10_E.csv; native plans "taxi 1".."taxi 4" (hash grouping in C++).
        # Caracal keeps the timestamps as text: SQLite's strftime parses them, DuckDB casts them.
  echo "TABLE|trips|$D/taxi_10_$E.csv|,|1|trip_id|trip_id:INT,vendor_name:TEXT,pickup_datetime:TEXT,dropoff_datetime:TEXT,passenger_count:INT,trip_distance:REAL,payment_type:TEXT,fare_amount:REAL,tip_amount:REAL,total_amount:REAL" > $W/taxi.spec
  cat > $W/taxi.sql <<'Q'
-- label: Q1
-- native: taxi 1
SELECT vendor_name, count(*) FROM trips GROUP BY vendor_name;
-- label: Q2
-- native: taxi 2
SELECT passenger_count, avg(total_amount) FROM trips GROUP BY passenger_count;
-- label: Q3
-- native: taxi 3
-- duckdb: SELECT passenger_count, extract(year FROM pickup_datetime::TIMESTAMP) AS y, count(*) FROM trips GROUP BY 1, 2;
SELECT passenger_count, strftime('%Y', pickup_datetime) AS y, count(*) FROM trips GROUP BY 1, 2;
-- label: Q4
-- native: taxi 4
-- duckdb: SELECT passenger_count, extract(year FROM pickup_datetime::TIMESTAMP) AS y, round(trip_distance) AS d, count(*) AS c FROM trips GROUP BY 1, 2, 3 ORDER BY y, c DESC;
SELECT passenger_count, strftime('%Y', pickup_datetime) AS y, round(trip_distance) AS d, count(*) AS c FROM trips GROUP BY 1, 2, 3 ORDER BY y, c DESC;
Q
  run taxi;;
*) echo "unknown experiment $x";;
esac; done
