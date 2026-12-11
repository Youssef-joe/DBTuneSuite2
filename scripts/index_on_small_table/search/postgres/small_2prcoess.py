import psycopg2
import multiprocessing
import time
import csv
import random
from pathlib import Path

# PostgreSQL connection details
POSTGRES_DB_PARAMS = {
    "host": "localhost",
    "port": 5432,          # change if your Postgres runs on a different port
    "user": "postgres",    # change to your Postgres user
    "password": "pwd",     # change to your Postgres password
    "dbname": "employees_small",  # change DB name if needed
}

# --- DBTuneSuite2: optional overrides from the environment (PGHOST, PGPORT, PGUSER, PGPASSWORD) ---
import os as _os
POSTGRES_DB_PARAMS["host"] = _os.environ.get("PGHOST", POSTGRES_DB_PARAMS["host"])
POSTGRES_DB_PARAMS["port"] = int(_os.environ.get("PGPORT", POSTGRES_DB_PARAMS["port"]))
POSTGRES_DB_PARAMS["user"] = _os.environ.get("PGUSER", POSTGRES_DB_PARAMS["user"])
POSTGRES_DB_PARAMS["password"] = _os.environ.get("PGPASSWORD", POSTGRES_DB_PARAMS["password"])

random.seed(42)

CSV_FILE = _os.path.join(_os.environ.get("SMALLTABLE_DATA_DIR", "/data/tw3090/employee"), "employeesindex_small.csv")  # Path to your CSV file

# Results CSV (change path/name if needed)
ROOT_DIR = Path(__file__).resolve().parents[4]  # repo root (scripts/index_on_small_table/<op>/postgres/x.py)
RESULTS_DIR = ROOT_DIR / "results"
RESULTS_DIR.mkdir(parents=True, exist_ok=True)
RESULTS_CSV = RESULTS_DIR / "postgres_index_small_search_2process.csv"


def init_results_csv():
    if not RESULTS_CSV.exists():
        with RESULTS_CSV.open("w", newline="") as f:
            writer = csv.writer(f)
            writer.writerow(["dbms", "label", "iteration", "execution_time", "response_time"])


def load_csv_data(csv_file, use_index, run_number):
    updates = []
    with open(csv_file, mode="r", newline="") as file:
        reader = csv.reader(file)
        next(reader)  # skip header
        for row in reader:
            # If using index, use hundreds1 (row[3]); otherwise longitude (row[4])
            condition_value = row[3] if use_index else row[4]
            modified_name = row[1] + str(run_number)
            updates.append((modified_name, condition_value))
    return updates


def update_task(process_id, use_index, updates, result_queue):
    try:
        conn = psycopg2.connect(**POSTGRES_DB_PARAMS)
        cursor = conn.cursor()
    except psycopg2.Error as e:
        print(f"Process {process_id} - connection failed: {e}")
        return

    updates_count = 0
    sql_template = (
        "SELECT COUNT(*) FROM employees WHERE hundreds1 = %s"
        if use_index
        else "SELECT COUNT(*) FROM employees WHERE longitude = %s"
    )

    start_cpu = time.process_time()

    for new_name, value in updates:
        try:
            cursor.execute(sql_template, (value,))
            # SELECT queries don't need commit, just count them
            updates_count += 1
        except psycopg2.Error as e:
            print(f"Process {process_id} error: {e}")
            conn.rollback()

    end_cpu = time.process_time()
    execution_time = end_cpu - start_cpu

    result_queue.put(execution_time)

    cursor.close()
    conn.close()
    print(f"Process {process_id} completed {updates_count} queries.")


def run_experiment(use_index, run_number):
    print(f"\n[Run {run_number}/10] Running experiment with {'INDEX' if use_index else 'NO INDEX'} (Postgres)...")

    updates = load_csv_data(CSV_FILE, use_index=use_index, run_number=run_number)
    sampled_updates = random.sample(updates, 200)
    updates_split = [sampled_updates[:100], sampled_updates[100:]]

    result_queue = multiprocessing.Queue()
    processes = []

    start_real_time = time.time()

    for i in range(2):
        p = multiprocessing.Process(
            target=update_task,
            args=(i + 1, use_index, updates_split[i], result_queue),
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

    # Map use_index to label: scan / nonclustered
    label = "nonclustered" if use_index else "scan"

    # Append timing to CSV
    with RESULTS_CSV.open("a", newline="") as f:
        writer = csv.writer(f)
        writer.writerow([
            "postgres",       # dbms label
            label,
            run_number,
            f"{execution_time:.6f}",
            f"{response_time:.6f}",
        ])


if __name__ == "__main__":
    init_results_csv()
    # First: no index (scan), then: with index (nonclustered)
    for i in range(1, 11):
        run_experiment(use_index=False, run_number=i)

    for i in range(1, 11):
        run_experiment(use_index=True, run_number=i)
