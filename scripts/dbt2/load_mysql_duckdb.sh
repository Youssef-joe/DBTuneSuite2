#!/usr/bin/env bash
# Generate the first paper's datasets and load them into MySQL, DuckDB and (optionally) PostgreSQL,
# with the database, table, index and procedure names the experiment scripts expect.
#
# Usage: bash load_mysql_duckdb.sh [dataset ...]      (default: all)
# Datasets: employees_index employees scanwin student_techdept store account employee_big tpch smalltable bulk
#
# Settings (environment):
#   BIG=10000000 SMALL=100000          row counts ("big" = 10^7 and "small" = 10^5 in the paper)
#   ACCOUNT_BIG=$BIG                   rows of the big vertical-partitioning table (account); 10^7 rows
#                                      need ~25 GB per CSV, so the Mac and Mint runs use 10^6
#   TPCH_SF_SMALL=0.01667 TPCH_SF_BIG=1.667   TPC-H scale factors (~10^5 / ~10^7 lineitem rows)
#   DATA_DIR=./data                    where the CSV files are written
#   REUSE_DATA=1                       use the CSVs already in DATA_DIR instead of generating them
#   DUCKDB_DIR (required)              where the DuckDB database files are written
#   MYSQL (default "mysql")            MySQL client command; credentials from ~/.my.cnf
#   PSQL (default "psql")              PostgreSQL client command; connection from PGHOST/PGPORT/PGUSER
#                                      (and PGPASSWORD or ~/.pgpass), the same variables base_postgres.sh reads
#   SYSTEMS="mysql duckdb"             which systems to load (any of: mysql duckdb postgres)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GEN="$HERE/../../data_generation"
BIG=${BIG:-10000000}; SMALL=${SMALL:-100000}; ACCOUNT_BIG=${ACCOUNT_BIG:-$BIG}
TPCH_SF_SMALL=${TPCH_SF_SMALL:-0.01667}; TPCH_SF_BIG=${TPCH_SF_BIG:-1.667}
DATA_DIR=${DATA_DIR:-$PWD/data}; mkdir -p "$DATA_DIR"; DATA_DIR=$(cd "$DATA_DIR" && pwd)
: "${DUCKDB_DIR:?set DUCKDB_DIR}"; mkdir -p "$DUCKDB_DIR"
MYSQL=${MYSQL:-mysql}; DUCKDB=${DUCKDB_BIN:-duckdb}; PY=${PYTHON:-python3}; PSQL=${PSQL:-psql}
SYSTEMS=${SYSTEMS:-mysql duckdb}

has() { [[ " $SYSTEMS " == *" $1 "* ]]; }
exp10() { $PY -c "import math,sys; print(int(math.log10(int(sys.argv[1]))))" "$1"; }
gen() { # gen <script> <n> : run a generator in DATA_DIR, feeding the row count on stdin
  # REUSE_DATA=1 keeps the CSVs already in DATA_DIR: the generators are seeded, but their output still
  # differs between Python versions, so load every system from one generated copy.
  [[ ${REUSE_DATA:-0} == 1 ]] && return 0
  (cd "$DATA_DIR" && echo "$2" | $PY "$GEN/$1" > /dev/null)
}
my() { $MYSQL "$@" 2> >(grep -v "Using a password" >&2); }
my_db() { # my_db <db> <sql> : recreate nothing, just run sql in db
  my --local-infile=1 "$1" -e "$2"
}
my_fresh() { my -e "DROP DATABASE IF EXISTS \`$1\`; CREATE DATABASE \`$1\`;"; }
my_load() { # my_load <db> <table> <csv> [sep]
  my_db "$1" "LOAD DATA LOCAL INFILE '$3' INTO TABLE \`$2\` FIELDS TERMINATED BY '${4:-,}' IGNORE ${5:-1} LINES;"
}
dk() { "$DUCKDB" "$DUCKDB_DIR/$1" -c "$2" > /dev/null; }
dk_fresh() { rm -f "$DUCKDB_DIR/$1" "$DUCKDB_DIR/$1.wal"; }
dk_load() { dk "$1" "COPY $2 FROM '$3' (HEADER ${4:-true}, DELIMITER '${5:-,}');"; }
pg() { # pg <db> <sql> : run sql in db, stop at the first error
  "$PSQL" -X -q -v ON_ERROR_STOP=1 -d "$1" -c "$2" > /dev/null
}
pg_fresh() { # database names are quoted: the scripts connect to e.g. "TPC_H1" with that exact case
  PGOPTIONS="-c client_min_messages=warning" "$PSQL" -X -q -v ON_ERROR_STOP=1 -d postgres -c "DROP DATABASE IF EXISTS \"$1\" WITH (FORCE);" -c "CREATE DATABASE \"$1\";" > /dev/null
}
pg_load() { # pg_load <db> <table> <csv> [sep] [header true|false]
  "$PSQL" -X -q -v ON_ERROR_STOP=1 -d "$1" -c "\\copy $2 FROM '$3' WITH (FORMAT csv, DELIMITER '${4:-,}', HEADER ${5:-true})" > /dev/null
}
count() { # count <db> <table>
  local m="" d="" p=""
  has mysql && m=$(my -N "$1" -e "SELECT COUNT(*) FROM \`$2\`")
  has duckdb && d=$("$DUCKDB" "$DUCKDB_DIR/$1" -noheader -list -c "SELECT COUNT(*) FROM $2")
  has postgres && p=$("$PSQL" -X -At -d "$1" -c "SELECT COUNT(*) FROM $2")
  echo "  $1.$2: mysql=${m:--} duckdb=${d:--} postgres=${p:--}"
}

EMP_DDL="(ssnum INT, name VARCHAR(255), lat INT, longitude INT, hundreds1 INT, hundreds2 INT)"

load_employees_index() { # covering_index, hash_vs_btree_*, fraction_scan_win/range
  local e; e=$(exp10 "$BIG"); gen employees/employees_index.py "$BIG"
  local f="$DATA_DIR/employeesindex_10_$e.csv"
  if has mysql; then
    my_fresh employees_index
    my_db employees_index "CREATE TABLE employees $EMP_DDL; CREATE TABLE employee $EMP_DDL;"
    my_load employees_index employees "$f"; my_load employees_index employee "$f"
    # fraction_scan_win/range: non-clustered index on hundreds2, none on longitude
    my_db employees_index "CREATE INDEX nc_hundreds2 ON employee(hundreds2);"
  fi
  if has duckdb; then
    dk_fresh employees_index
    dk employees_index "CREATE TABLE employees $EMP_DDL; CREATE TABLE employee $EMP_DDL;"
    dk_load employees_index employees "$f"; dk_load employees_index employee "$f"
    dk employees_index "CREATE INDEX nc_hundreds2 ON employee(hundreds2);"
  fi
  if has postgres; then
    pg_fresh employees_index
    pg employees_index "CREATE TABLE employees $EMP_DDL; CREATE TABLE employee $EMP_DDL;"
    pg_load employees_index employees "$f"; pg_load employees_index employee "$f"
    pg employees_index "CREATE INDEX nc_hundreds2 ON employee(hundreds2); ANALYZE;"
  fi
  count employees_index employees; count employees_index employee
}

load_employees() { # clustered_nonclustered_noIndex: employee_ssnum, clustered on ssnum
  local e; e=$(exp10 "$BIG")
  # employees_ssnum.py writes the same file name as employees_index.py (employeesindex_10_N.csv):
  # generate it in a subfolder and keep it as employeesssnum_10_N.csv, so the two never overwrite each other.
  local f="$DATA_DIR/employeesssnum_10_$e.csv"
  if [[ ${REUSE_DATA:-0} != 1 ]]; then
    mkdir -p "$DATA_DIR/ssnum_gen"
    (cd "$DATA_DIR/ssnum_gen" && echo "$BIG" | $PY "$GEN/employees/employees_ssnum.py" > /dev/null)
    mv "$DATA_DIR/ssnum_gen/employeesindex_10_$e.csv" "$f"; rmdir "$DATA_DIR/ssnum_gen"
  fi
  local ddl="(ssnum INT PRIMARY KEY, ssnumpermuted1 INT, ssnumpermuted2 INT, name VARCHAR(255), lat INT, longitude INT, hundreds1 INT, hundreds2 INT)"
  if has mysql; then
    my_fresh employees; my_db employees "CREATE TABLE employee_ssnum $ddl;"
    my_load employees employee_ssnum "$f"
    my_db employees "CREATE INDEX nc ON employee_ssnum(ssnumpermuted1);"
  fi
  if has duckdb; then
    dk_fresh employees; dk employees "CREATE TABLE employee_ssnum $ddl;"
    dk_load employees employee_ssnum "$f"
    dk employees "CREATE INDEX nc ON employee_ssnum(ssnumpermuted1);"
  fi
  if has postgres; then # clustered index = primary key, with the table physically ordered on it (CLUSTER)
    pg_fresh employees; pg employees "CREATE TABLE employee_ssnum $ddl;"
    pg_load employees employee_ssnum "$f"
    pg employees "CLUSTER employee_ssnum USING employee_ssnum_pkey; CREATE INDEX nc ON employee_ssnum(ssnumpermuted1); ANALYZE;"
  fi
  count employees employee_ssnum
}

load_scanwin() { # fraction_scan_win/multipoint
  local e; e=$(exp10 "$BIG"); gen employees/scanwin_multipoint.py "$BIG"
  local f="$DATA_DIR/scanwin_multipoint_10_$e.csv"
  local ddl="(onepercent1 INT, onepercent2 INT, fivepercent1 INT, fivepercent2 INT, tenpercent1 INT, tenpercent2 INT, twentypercent1 INT, twentypercent2 INT)"
  local idx="CREATE INDEX idx_onepercent1 ON scanwin_multipoint(onepercent1); CREATE INDEX idx_fivepercent1 ON scanwin_multipoint(fivepercent1); CREATE INDEX idx_tenpercent1 ON scanwin_multipoint(tenpercent1); CREATE INDEX idx_twentypercent1 ON scanwin_multipoint(twentypercent1);"
  if has mysql; then
    my_fresh scanwin_multipoint; my_db scanwin_multipoint "CREATE TABLE scanwin_multipoint $ddl;"
    my_load scanwin_multipoint scanwin_multipoint "$f"; my_db scanwin_multipoint "$idx"
  fi
  if has duckdb; then
    dk_fresh scanwin_multipoint; dk scanwin_multipoint "CREATE TABLE scanwin_multipoint $ddl;"
    dk_load scanwin_multipoint scanwin_multipoint "$f"; dk scanwin_multipoint "$idx"
  fi
  if has postgres; then
    pg_fresh scanwin_multipoint; pg scanwin_multipoint "CREATE TABLE scanwin_multipoint $ddl;"
    pg_load scanwin_multipoint scanwin_multipoint "$f"; pg scanwin_multipoint "$idx ANALYZE;"
  fi
  count scanwin_multipoint scanwin_multipoint
}

load_student_techdept() { # correlated_subquery, unneeded_distinct_eliminate ("small" = 10^4 employees)
  local n=$((SMALL / 10)) e; e=$(exp10 "$n"); gen employee_stu_dept/employee_stu_dpt_uniform.py "$n"
  local ddl="CREATE TABLE employee (ssnum INT, name VARCHAR(25), dept VARCHAR(25), salary DECIMAL(10,2), numfriends INT);
             CREATE TABLE student (ssnum INT, name VARCHAR(50), course VARCHAR(50), grade INT);
             CREATE TABLE techdept (dept VARCHAR(25), manager VARCHAR(25), location VARCHAR(50));"
  local db=student_techdept_small
  if has mysql; then
    my_fresh $db; my_db $db "$ddl"
    my_load $db employee "$DATA_DIR/employees_uniform_10_$e.csv"
    my_load $db student "$DATA_DIR/students_uniform_10_$e.csv"
    my_load $db techdept "$DATA_DIR/techdept_uniform_10_$e.csv"
  fi
  if has duckdb; then
    dk_fresh $db; dk $db "$ddl"
    dk_load $db employee "$DATA_DIR/employees_uniform_10_$e.csv"
    dk_load $db student "$DATA_DIR/students_uniform_10_$e.csv"
    dk_load $db techdept "$DATA_DIR/techdept_uniform_10_$e.csv"
    ln -sf "$db" "$DUCKDB_DIR/$db.duckdb"   # unneeded_distinct_eliminate uses the .duckdb name
  fi
  if has postgres; then
    pg_fresh $db; pg $db "$ddl"
    pg_load $db employee "$DATA_DIR/employees_uniform_10_$e.csv"
    pg_load $db student "$DATA_DIR/students_uniform_10_$e.csv"
    pg_load $db techdept "$DATA_DIR/techdept_uniform_10_$e.csv"
    pg $db "ANALYZE;"
  fi
  count $db employee; count $db techdept
}

load_store() { # Aggregate_Maintenance_triggers (MySQL, PostgreSQL: DuckDB has no triggers; the scripts create the triggers)
  local n=$SMALL e; e=$(exp10 "$n"); gen store/outstanding_uniform.py "$n"
  (cd "$DATA_DIR" && $PY "$GEN/store/triggers_inserts.py" > /dev/null)
  local db=store_new_10_$e
  local ddl="CREATE TABLE orders (ordernum INT, itemnum INT, quantity INT, storeid VARCHAR(20), vendorid VARCHAR(20));
             CREATE TABLE store (storeid VARCHAR(20), name VARCHAR(25));
             CREATE TABLE item (itemnum INT, price INT);
             CREATE TABLE vendorOutstanding (vendorid VARCHAR(20), amount INT);
             CREATE TABLE storeOutstanding (storeid VARCHAR(20), amount INT);"
  if has mysql; then
    my_fresh "$db"
    my_db "$db" "$ddl"
    for t in orders store item vendorOutstanding storeOutstanding; do
      my_load "$db" $t "$DATA_DIR/${t}_10_$e.csv"
    done
    SYSTEMS=mysql count "$db" orders
  fi
  if has postgres; then
    pg_fresh "$db"; pg "$db" "$ddl"
    for t in orders store item vendorOutstanding storeOutstanding; do
      pg_load "$db" $t "$DATA_DIR/${t}_10_$e.csv"
    done
    pg "$db" "ANALYZE;"
    SYSTEMS=postgres count "$db" orders
  fi
  echo "  trigger input: $DATA_DIR/triggers_input.csv (set TRIGGER_INPUT to this path)"
}

load_account() { # vertical_partition_*: generated1 = small, generated2 = big
  local i=1 n e
  for n in "$SMALL" "$ACCOUNT_BIG"; do
    e=$(exp10 "$n"); gen account/account.py "$n"
    local db=generated$i
    local ddl="CREATE TABLE account (id INT PRIMARY KEY, balance TEXT, homeaddress TEXT);
               CREATE TABLE account1 (id INT PRIMARY KEY, balance TEXT);
               CREATE TABLE account2 (id INT PRIMARY KEY, homeaddress TEXT);"
    if has mysql; then
      my_fresh $db; my_db $db "$ddl"
      for t in account account1 account2; do my_load $db $t "$DATA_DIR/${t}_10_$e.csv"; done
    fi
    if has duckdb; then
      dk_fresh $db; dk $db "$ddl"
      for t in account account1 account2; do dk_load $db $t "$DATA_DIR/${t}_10_$e.csv"; done
    fi
    if has postgres; then
      pg_fresh $db; pg $db "$ddl"
      for t in account account1 account2; do pg_load $db $t "$DATA_DIR/${t}_10_$e.csv"; done
      pg $db "ANALYZE;"
    fi
    count $db account; i=$((i + 1))
  done
}

load_employee_big() { # loop_with_cursor (MySQL, PostgreSQL): employee table and the fetch_employee() cursor procedure
  local e; e=$(exp10 "$BIG"); gen employees/employees_index.py "$BIG"
  if has postgres; then
    pg_fresh employee_big
    pg employee_big "CREATE TABLE employee $EMP_DDL;"
    pg_load employee_big employee "$DATA_DIR/employeesindex_10_$e.csv"
    pg employee_big "ALTER TABLE employee ADD PRIMARY KEY (ssnum); ANALYZE;"
    # Same loop as the MySQL procedure: open a cursor over employee and fetch it row by row.
    # A PostgreSQL procedure cannot return a result set per row, so the fetched values stay in variables.
    pg employee_big 'CREATE PROCEDURE fetch_employee()
LANGUAGE plpgsql AS $$
DECLARE
  emp_ssnum INT; emp_name VARCHAR(255);
  emp_lat INT; emp_longitude INT;
  emp_hundreds1 INT; emp_hundreds2 INT;
  emp_cursor CURSOR FOR SELECT ssnum, name, lat, longitude, hundreds1, hundreds2 FROM employee;
BEGIN
  OPEN emp_cursor;
  LOOP
    FETCH emp_cursor INTO emp_ssnum, emp_name, emp_lat, emp_longitude, emp_hundreds1, emp_hundreds2;
    EXIT WHEN NOT FOUND;
  END LOOP;
  CLOSE emp_cursor;
END $$;'
    # Comparable version (asked for on 2026-12-14): the same cursor loop in a set-returning function,
    # so, like the plain SELECT, every row is sent to the client.
    pg employee_big 'CREATE FUNCTION fetch_employee_rows()
RETURNS TABLE (ssnum INT, name VARCHAR(255), lat INT, longitude INT, hundreds1 INT, hundreds2 INT)
LANGUAGE plpgsql AS $$
DECLARE
  emp_cursor CURSOR FOR SELECT e.ssnum, e.name, e.lat, e.longitude, e.hundreds1, e.hundreds2 FROM employee e;
BEGIN
  OPEN emp_cursor;
  LOOP
    FETCH emp_cursor INTO ssnum, name, lat, longitude, hundreds1, hundreds2;
    EXIT WHEN NOT FOUND;
    RETURN NEXT;
  END LOOP;
  CLOSE emp_cursor;
END $$;'
    SYSTEMS=postgres count employee_big employee
  fi
  has mysql || return 0
  my_fresh employee_big
  my_db employee_big "CREATE TABLE employee $EMP_DDL;"
  my_load employee_big employee "$DATA_DIR/employeesindex_10_$e.csv"
  my_db employee_big "ALTER TABLE employee ADD PRIMARY KEY (ssnum);"
  my employee_big <<'SQL'
DELIMITER //
CREATE PROCEDURE fetch_employee()
BEGIN
  DECLARE done INT DEFAULT FALSE;
  DECLARE emp_ssnum INT; DECLARE emp_name VARCHAR(255);
  DECLARE emp_lat INT; DECLARE emp_longitude INT;
  DECLARE emp_hundreds1 INT; DECLARE emp_hundreds2 INT;
  DECLARE emp_cursor CURSOR FOR SELECT ssnum, name, lat, longitude, hundreds1, hundreds2 FROM employee;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET done = TRUE;
  OPEN emp_cursor;
  read_loop: LOOP
    FETCH emp_cursor INTO emp_ssnum, emp_name, emp_lat, emp_longitude, emp_hundreds1, emp_hundreds2;
    IF done THEN LEAVE read_loop; END IF;
    SELECT emp_ssnum AS SSN, emp_name AS Name, emp_lat AS Latitude, emp_longitude AS Longitude, emp_hundreds1, emp_hundreds2;
  END LOOP;
  CLOSE emp_cursor;
END //
DELIMITER ;
SQL
  SYSTEMS=mysql count employee_big employee
}

TPCH_TABLES="region nation supplier customer part partsupp orders lineitem"
TPCH_MYSQL_DDL="
CREATE TABLE region (r_regionkey INT PRIMARY KEY, r_name CHAR(25), r_comment VARCHAR(152));
CREATE TABLE nation (n_nationkey INT PRIMARY KEY, n_name CHAR(25), n_regionkey INT, n_comment VARCHAR(152));
CREATE TABLE supplier (s_suppkey INT PRIMARY KEY, s_name CHAR(25), s_address VARCHAR(40), s_nationkey INT, s_phone CHAR(15), s_acctbal DECIMAL(15,2), s_comment VARCHAR(101));
CREATE TABLE customer (c_custkey INT PRIMARY KEY, c_name VARCHAR(25), c_address VARCHAR(40), c_nationkey INT, c_phone CHAR(15), c_acctbal DECIMAL(15,2), c_mktsegment CHAR(10), c_comment VARCHAR(117));
CREATE TABLE part (p_partkey INT PRIMARY KEY, p_name VARCHAR(55), p_mfgr CHAR(25), p_brand CHAR(10), p_type VARCHAR(25), p_size INT, p_container CHAR(10), p_retailprice DECIMAL(15,2), p_comment VARCHAR(23));
CREATE TABLE partsupp (ps_partkey INT, ps_suppkey INT, ps_availqty INT, ps_supplycost DECIMAL(15,2), ps_comment VARCHAR(199), PRIMARY KEY (ps_partkey, ps_suppkey));
CREATE TABLE orders (o_orderkey INT PRIMARY KEY, o_custkey INT, o_orderstatus CHAR(1), o_totalprice DECIMAL(15,2), o_orderdate DATE, o_orderpriority CHAR(15), o_clerk CHAR(15), o_shippriority INT, o_comment VARCHAR(79));
CREATE TABLE lineitem (l_orderkey INT, l_partkey INT, l_suppkey INT, l_linenumber INT, l_quantity DECIMAL(15,2), l_extendedprice DECIMAL(15,2), l_discount DECIMAL(15,2), l_tax DECIMAL(15,2), l_returnflag CHAR(1), l_linestatus CHAR(1), l_shipdate DATE, l_commitdate DATE, l_receiptdate DATE, l_shipinstruct CHAR(25), l_shipmode CHAR(10), l_comment VARCHAR(44), PRIMARY KEY (l_orderkey, l_linenumber));"
# PostgreSQL version of the MySQL procedure: 199 lookups by l_partkey (PL/pgSQL prepares the query once).
TPCH_PG_GET_LINEITEMS='CREATE PROCEDURE get_lineitems()
LANGUAGE plpgsql AS $$
DECLARE
  i INT := 1;
BEGIN
  WHILE i < 200 LOOP
    PERFORM * FROM lineitem WHERE l_partkey = i;
    i := i + 1;
  END LOOP;
END $$;'

load_tpch() { # retrieve_needed_columns, looping_in_stored_procedures, denormalization, bulk loading
  local name sf
  for name in tpch_small tpch_big; do
    [[ $name == tpch_small ]] && sf=$TPCH_SF_SMALL || sf=$TPCH_SF_BIG
    local tmp; tmp="$DATA_DIR/$name"; mkdir -p "$tmp"
    # DuckDB's TPC-H extension generates the data; the CSVs feed MySQL (and bulk-loading experiments).
    rm -f "$tmp/gen.duckdb"
    "$DUCKDB" "$tmp/gen.duckdb" -c "INSTALL tpch; LOAD tpch; CALL dbgen(sf=$sf);" > /dev/null
    local t
    for t in $TPCH_TABLES; do
      "$DUCKDB" "$tmp/gen.duckdb" -c "COPY $t TO '$tmp/$t.tbl' (HEADER false, DELIMITER '|');" > /dev/null
    done
    if has duckdb; then
      local f="$name"; [[ $name == tpch_small ]] && f=tpch_small.duckdb
      rm -f "$DUCKDB_DIR/$f"; mv "$tmp/gen.duckdb" "$DUCKDB_DIR/$f"
    else
      rm -f "$tmp/gen.duckdb"
    fi
    if has mysql; then
      my_fresh $name; my_db $name "$TPCH_MYSQL_DDL"
      for t in $TPCH_TABLES; do my_load $name $t "$tmp/$t.tbl" '|' 0; done
      if [[ $name == tpch_big ]]; then
        my $name <<'SQL'
DELIMITER //
CREATE PROCEDURE get_lineitems()
BEGIN
  DECLARE i INT DEFAULT 1;
  PREPARE stmt FROM 'SELECT * FROM lineitem WHERE l_partkey = ?';
  WHILE i < 200 DO
    SET @param = i;
    EXECUTE stmt USING @param;
    SET i = i + 1;
  END WHILE;
  DEALLOCATE PREPARE stmt;
END //
DELIMITER ;
SQL
      fi
    fi
    if has postgres; then # same DDL as MySQL (it is standard SQL)
      pg_fresh $name; pg $name "$TPCH_MYSQL_DDL"
      for t in $TPCH_TABLES; do pg_load $name $t "$tmp/$t.tbl" '|' false; done
      pg $name "ANALYZE;"
      [[ $name == tpch_big ]] && pg $name "$TPCH_PG_GET_LINEITEMS"
      echo "  $name.lineitem: postgres=$("$PSQL" -X -At -d $name -c 'SELECT COUNT(*) FROM lineitem')"
    fi
    if has mysql; then echo "  $name.lineitem: mysql=$(my -N $name -e 'SELECT COUNT(*) FROM lineitem')"; fi  # (an "&&" here ended the script under set -e without mysql)
  done
}

load_smalltable() { # index_on_small_table (MySQL, PostgreSQL; Python): 10^3 rows (employees_small) and 10^4 (employees_small4)
  local n db csv
  for n in 10000 1000; do  # the generator always writes employeesindex_small.csv
    gen employees/employees_smalltable.py "$n"
    if [[ $n == 10000 ]]; then
      [[ ${REUSE_DATA:-0} == 1 ]] || mv "$DATA_DIR/employeesindex_small.csv" "$DATA_DIR/employeesindex_small4.csv"
      db=employees_small4; csv=employeesindex_small4.csv
    else
      db=employees_small; csv=employeesindex_small.csv
    fi
    if has postgres; then # clustered = primary key, table ordered on it
      pg_fresh $db
      pg $db "CREATE TABLE employees (ssnum INT PRIMARY KEY, name VARCHAR(255), lat INT, longitude INT, hundreds1 INT, hundreds2 INT);"
      pg_load $db employees "$DATA_DIR/$csv"
      pg $db "CLUSTER employees USING employees_pkey; CREATE INDEX nc_hundreds1 ON employees(hundreds1); CREATE INDEX nc_hundreds2 ON employees(hundreds2); ANALYZE;"
      SYSTEMS=postgres count $db employees
    fi
    has mysql || continue
    my_fresh $db
    my_db $db "CREATE TABLE employees (ssnum INT PRIMARY KEY, name VARCHAR(255), lat INT, longitude INT, hundreds1 INT, hundreds2 INT);"
    my_load $db employees "$DATA_DIR/$csv"
    my_db $db "CREATE INDEX nc_hundreds1 ON employees(hundreds1); CREATE INDEX nc_hundreds2 ON employees(hundreds2);"
    SYSTEMS=mysql count $db employees
  done
  echo "  CSV folder: $DATA_DIR (set SMALLTABLE_DATA_DIR to this path)"
}

load_bulk() { # bulk_loading_data: empty lineitem tables to load into (needs load_tpch first for the .tbl files)
  local small="$DATA_DIR/tpch_small/lineitem.tbl" big="$DATA_DIR/tpch_big/lineitem.tbl"
  [[ -f $small && -f $big ]] || { echo "  run the tpch dataset first"; return 1; }
  if has mysql; then
    local db
    for db in TPC_H1 TPC_H2; do
      my_fresh $db
      my_db $db "CREATE TABLE LINEITEM (L_ORDERKEY INT, L_PARTKEY INT, L_SUPPKEY INT, L_LINENUMBER INT, L_QUANTITY DECIMAL(15,2), L_EXTENDEDPRICE DECIMAL(15,2), L_DISCOUNT DECIMAL(15,2), L_TAX DECIMAL(15,2), L_RETURNFLAG CHAR(1), L_LINESTATUS CHAR(1), L_SHIPDATE DATE, L_COMMITDATE DATE, L_RECEIPTDATE DATE, L_SHIPINSTRUCT CHAR(25), L_SHIPMODE CHAR(10), L_COMMENT VARCHAR(44), PRIMARY KEY (L_ORDERKEY, L_LINENUMBER));"
    done
  fi
  if has postgres; then # the scripts connect to "TPC_H1" (small) and "TPC_H2" (big) and load into lineitem
    local db
    for db in TPC_H1 TPC_H2; do
      pg_fresh $db
      pg $db "CREATE TABLE lineitem (l_orderkey INT, l_partkey INT, l_suppkey INT, l_linenumber INT, l_quantity DECIMAL(15,2), l_extendedprice DECIMAL(15,2), l_discount DECIMAL(15,2), l_tax DECIMAL(15,2), l_returnflag CHAR(1), l_linestatus CHAR(1), l_shipdate DATE, l_commitdate DATE, l_receiptdate DATE, l_shipinstruct CHAR(25), l_shipmode CHAR(10), l_comment VARCHAR(44), PRIMARY KEY (l_orderkey, l_linenumber));"
    done
  fi
  if has duckdb; then
    dk_fresh bulk_lineitem
    dk bulk_lineitem "CREATE TABLE lineitem (l_orderkey INT, l_partkey INT, l_suppkey INT, l_linenumber INT, l_quantity DECIMAL(15,2), l_extendedprice DECIMAL(15,2), l_discount DECIMAL(15,2), l_tax DECIMAL(15,2), l_returnflag CHAR(1), l_linestatus CHAR(1), l_shipdate DATE, l_commitdate DATE, l_receiptdate DATE, l_shipinstruct CHAR(25), l_shipmode CHAR(10), l_comment VARCHAR(44));"
  fi
  echo "  BULK_LINEITEM_SMALL=$small BULK_LINEITEM_BIG=$big DUCKDB_BULK_DB=$DUCKDB_DIR/bulk_lineitem"
}

ALL="employees_index employees scanwin student_techdept store account employee_big tpch smalltable bulk"
for d in ${@:-$ALL}; do
  echo "== $d"; "load_$d"
done
