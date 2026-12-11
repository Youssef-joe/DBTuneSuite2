import psycopg2
import multiprocessing
import time
import csv
import random
from pathlib import Path

# PostgreSQL connection details
POSTGRES_DB_PARAMS = {
    "host": "localhost",
    "port": 5432,           # change if your Postgres runs on a different port
    "user": "postgres",     # change to your Postgres user
    "password": "pwd",      # change to your Postgres password
    "dbname": "employees_small",  # 10^3 rows, 2 processes (the paper's small case; was employees_small4)
}

# --- DBTuneSuite2: optional overrides from the environment (PGHOST, PGPORT, PGUSER, PGPASSWORD) ---
import os as _os
POSTGRES_DB_PARAMS["host"] = _os.environ.get("PGHOST", POSTGRES_DB_PARAMS["host"])
POSTGRES_DB_PARAMS["port"] = int(_os.environ.get("PGPORT", POSTGRES_DB_PARAMS["port"]))
POSTGRES_DB_PARAMS["user"] = _os.environ.get("PGUSER", POSTGRES_DB_PARAMS["user"])
POSTGRES_DB_PARAMS["password"] = _os.environ.get("PGPASSWORD", POSTGRES_DB_PARAMS["password"])

random.seed(42)

CSV_FILE = _os.path.join(_os.environ.get("SMALLTABLE_DATA_DIR", "/data/tw3090/employee"), "employeesindex_small.csv")  # Path to your CSV file (10^3 rows; was _small4)

# Results CSV (change path/name if needed)
ROOT_DIR = Path(__file__).resolve().parents[4]  # repo root (scripts/index_on_small_table/<op>/postgres/x.py)
RESULTS_DIR = ROOT_DIR / "results"
RESULTS_DIR.mkdir(parents=True, exist_ok=True)
RESULTS_CSV = RESULTS_DIR / "postgres_index_small_update_2process.csv"


def init_results_csv():
    if not RESULTS_CSV.exists():
        with RESULTS_CSV.open("w", newline="") as f:
            writer = csv.writer(f)
            writer.writerow(["dbms", "label", "iteration", "execution_time", "response_time"])


def load_csv_data(csv_file, index_type, run_number):
    updates = []
    with open(csv_file, mode="r", newline="") as file:
        reader = csv.reader(file)
        next(reader)  # skip header
        for row in reader:
            if index_type == "clustered":
                condition_value = row[2]  # ssnum
            elif index_type == "nonclustered":
                condition_value = row[4]  # hundreds2
            else:  # scan
                condition_value = row[5]  # longitude
            modified_name = row[1] + str(run_number)
            updates.append((modified_name, condition_value))
    return updates


def update_task(process_id, index_type, updates, result_queue):
    try:
        conn = psycopg2.connect(**POSTGRES_DB_PARAMS)
        cursor = conn.cursor()
    except psycopg2.Error as e:
        print(f"Process {process_id} - connection failed: {e}")
        return

    updates_count = 0

    # Postgres has no FORCE INDEX, so we just write normal UPDATEs and rely on the planner.
    if index_type == "clustered":
        sql_template = "UPDATE employees SET name = %s WHERE ssnum = %s"
    elif index_type == "nonclustered":
        sql_template = "UPDATE employees SET name = %s WHERE hundreds2 = %s"
    else:  # scan
        sql_template = "UPDATE employees SET name = %s WHERE longitude = %s"

    start_cpu = time.process_time()

    for new_name, value in updates:
        try:
            cursor.execute(sql_template, (new_name, value))
            conn.commit()
            updates_count += 1
        except psycopg2.Error as e:
            print(f"Process {process_id} error: {e}")
            conn.rollback()

    end_cpu = time.process_time()
    execution_time = end_cpu - start_cpu
    result_queue.put(execution_time)

    cursor.close()
    conn.close()
    print(f"Process {process_id} completed {updates_count} updates.")


def run_experiment(index_type, run_number):
    print(f"\n[Run {run_number}/10] Running experiment with {index_type.upper()} index (Postgres)...")

    updates = load_csv_data(CSV_FILE, index_type=index_type, run_number=run_number)
    sampled_updates = random.sample(updates, 200)
    updates_split = [sampled_updates[:100], sampled_updates[100:]]

    result_queue = multiprocessing.Queue()
    processes = []

    start_real_time = time.time()

    for i in range(2):
        p = multiprocessing.Process(
            target=update_task,
            args=(i + 1, index_type, updates_split[i], result_queue)
        )
        processes.append(p)
        p.start()

    for p in processes:
        p.join()

    end_real_time = time.time()
    response_time = end_real_time - start_real_time
    execution_time = sum(result_queue.get() for _ in range(2))

    print("Experiment completed.")
    print(f"  Response Time (Real):   {response_time:.4f} seconds")
    print(f"  Execution Time (CPU):   {execution_time:.4f} seconds")

    # Append timing to CSV
    with RESULTS_CSV.open("a", newline="") as f:
        writer = csv.writer(f)
        writer.writerow([
            "postgres",        # dbms label
            index_type,        # label: scan / nonclustered / clustered
            run_number,
            f"{execution_time:.6f}",
            f"{response_time:.6f}",
        ])


if __name__ == "__main__":
    init_results_csv()
    for i in range(1, 11):
        run_experiment(index_type="scan", run_number=i)
    for i in range(1, 11):
        run_experiment(index_type="nonclustered", run_number=i)
    for i in range(1, 11):
        run_experiment(index_type="clustered", run_number=i)
