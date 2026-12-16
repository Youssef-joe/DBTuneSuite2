import time
from tqdm import tqdm
import psycopg2

# === PostgreSQL Configuration ===
POSTGRES_CONFIG = {
    "host": "localhost",
    "port": 10000,                  # change if needed
    "user": "aa10733",
    "dbname": "TPC_H1",
}

# --- DBTuneSuite2: optional overrides from the environment (PGHOST, PGPORT, PGUSER, PGPASSWORD) ---
import os as _os
POSTGRES_CONFIG["host"] = _os.environ.get("PGHOST", POSTGRES_CONFIG["host"])
POSTGRES_CONFIG["port"] = int(_os.environ.get("PGPORT", POSTGRES_CONFIG["port"]))
POSTGRES_CONFIG["user"] = _os.environ.get("PGUSER", POSTGRES_CONFIG["user"])
if _os.environ.get("PGPASSWORD"):
    POSTGRES_CONFIG["password"] = _os.environ["PGPASSWORD"]


# DBTuneSuite2: COPY ... FROM '<file>' is read by the PostgreSQL server process, which often cannot read
# the user's folders (e.g. /root in the container). Stage the data in a folder it can read.
import shutil as _shutil
STAGE_DIR = _os.environ.get("BULK_STAGE_DIR", "/tmp/dbtune_bulk")
_os.makedirs(STAGE_DIR, exist_ok=True); _os.chmod(STAGE_DIR, 0o755)
def _stage(path):
    dst = _os.path.join(STAGE_DIR, _os.path.basename(_os.path.dirname(_os.path.abspath(path))) + "_" + _os.path.basename(path))
    if not (_os.path.exists(dst) and _os.path.getsize(dst) == _os.path.getsize(path)):
        _shutil.copyfile(path, dst)
    _os.chmod(dst, 0o644)
    return dst
COLUMN_COUNT = 16  # Number of columns in the lineitem table

# === Establish connection and clear the table ===
def setup_postgres():
    conn = psycopg2.connect(**POSTGRES_CONFIG)
    cursor = conn.cursor()
    # No "USE" in Postgres; DB is selected at connect time
    cursor.execute("DELETE FROM lineitem;")
    conn.commit()
    return conn
# === Method 1: COPY FROM (server reads the file) ===
def load_data_copy(file_path, conn):
    cursor = conn.cursor()
    cursor.execute("DELETE FROM lineitem;")

    start_real_time = time.time()
    start_cpu_time = time.process_time()

    # TPC-H files are pipe-delimited; use TEXT with DELIMITER '|'
    with open(file_path, "r", encoding="utf-8", errors="ignore") as f:
        cursor.execute(
                f"""
                COPY lineitem (
                        l_orderkey, l_partkey, l_suppkey, l_linenumber,
                        l_quantity, l_extendedprice, l_discount, l_tax,
                        l_returnflag, l_linestatus, l_shipdate, l_commitdate,
                        l_receiptdate, l_shipinstruct, l_shipmode, l_comment
                )
                FROM '{_os.path.abspath(file_path)}'
                DELIMITER '|';
                """
        )
    conn.commit()

    end_real_time = time.time()
    end_cpu_time = time.process_time()

    return end_real_time - start_real_time, end_cpu_time - start_cpu_time

# === Method 2: Single-row INSERT ===
def single_row_insert_experiment(file_path, conn):
    cursor = conn.cursor()
    insert_query = """
        INSERT INTO lineitem (
            l_orderkey, l_partkey, l_suppkey, l_linenumber,
            l_quantity, l_extendedprice, l_discount, l_tax,
            l_returnflag, l_linestatus, l_shipdate, l_commitdate,
            l_receiptdate, l_shipinstruct, l_shipmode, l_comment
        ) VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
    """

    start_real_time = time.time()
    start_cpu_time = time.process_time()

    with open(file_path, "r", encoding="utf-8", errors="ignore") as f:
        for line in tqdm(f, desc="Inserting rows"):
            fields = line.strip().split("|")
            cursor.execute(insert_query, fields[:COLUMN_COUNT])
            conn.commit()  # mirrors your original behavior

    end_real_time = time.time()
    end_cpu_time = time.process_time()

    return end_real_time - start_real_time, end_cpu_time - start_cpu_time

# === Experiment: Compare the two import methods ===
def run_combined_experiment(tbl_file_path):
    print("\n=== Method 1: COPY FROM (client-side) ===")
    for run in range(1, 11):
        print(f"\n[COPY] Run #{run}")
        conn = setup_postgres()
        response_time, execution_time = load_data_copy(tbl_file_path, conn)

        cursor = conn.cursor()
        cursor.execute("SELECT COUNT(*) FROM lineitem;")  # confirm loaded
        row_count = cursor.fetchone()[0]
        conn.close()

        print(f"  Response Time: {response_time:.4f}s")
        print(f"  Execution Time: {execution_time:.4f}s")
        print(f"  Rows Inserted: {row_count} {'OK' if row_count == EXPECTED_ROWS else 'MISMATCH'}")

    print("\n=== Method 2: Row-by-row INSERT ===")
    for run in range(1, 11):
        print(f"\n[INSERT] Run #{run}")
        conn = setup_postgres()
        response_time, execution_time = single_row_insert_experiment(tbl_file_path, conn)

        cursor = conn.cursor()
        cursor.execute("SELECT COUNT(*) FROM lineitem;")
        row_count = cursor.fetchone()[0]
        conn.close()

        print(f"  Response Time: {response_time:.4f}s")
        print(f"  Execution Time: {execution_time:.4f}s")
        print(f"  Rows Inserted: {row_count} {'OK' if row_count == EXPECTED_ROWS else 'MISMATCH'}")

# === Run the experiment ===
tbl_file_path = _os.environ.get("BULK_LINEITEM_SMALL", "./database1/lineitem.tbl")  # path to your .tbl file
EXPECTED_ROWS = sum(1 for _ in open(tbl_file_path)) if _os.path.exists(tbl_file_path) else 120515  # rows in the data file
tbl_file_path = _stage(tbl_file_path)  # before any timing
run_combined_experiment(tbl_file_path)
