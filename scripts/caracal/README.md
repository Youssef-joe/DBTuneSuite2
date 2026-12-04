# Caracal vs PostgreSQL: contention and TPC-C experiments

Caracal (Qadah et al., SOSP 2021) is a deterministic, epoch-based concurrency control system.
We use the research fork https://github.com/luoashley/felis (branch `cloudlab-caracal`) on a single
machine, with PostgreSQL 16 on the same machine for the comparison.

Caracal is not a SQL system: it runs its own built-in YCSB and TPC-C workloads. Its measured path is
in-memory execution only (no write-ahead log, no fsync, no recovery), so PostgreSQL runs with
`synchronous_commit=off`.

## Experiments

| Script | What it runs |
|---|---|
| `grid_ycsb.sh` | 10 updates per transaction on a 10^3 or 10^4-row table, uniform or skewed (Zipf 0.9) keys. Caracal 8 threads, 10 runs; PostgreSQL 2/8/10 clients, 5 x 30 s runs. Both systems use the same key sequences. |
| `grid_pg_ordered.sh` | The same workload in PostgreSQL with rows locked in key order (no deadlocks). |
| `grid_tpcc_caracal.sh` | Caracal TPC-C, 1/2/4/8 warehouses, one warm-up run then 10 runs. |
| `grid_tpcc.sh`, `bb_tpcc.sh` | PostgreSQL TPC-C with BenchBase, 1/2/4/8 warehouses, 2/8/10 terminals, Serializable and Read Committed. |
| `make_tables.py` | LaTeX tables and figures from the result CSVs. |

Results from the first run (8-thread laptop, Intel i5-1035G1, 7.6 GB RAM) are in `results/`. The Caracal rows of `grid_tpcc_20261204_1533.csv` are superseded by `grid_tpcc_caracal_20261204_1721.csv` (W = 8 needed more huge pages); its PostgreSQL rows are used for W = 1, 2, 4, and `grid_tpcc_20261204_1728.csv` holds PostgreSQL W = 8.

## Setup (Ubuntu 24.04 / Linux Mint 22)

The scripts expect this layout: `~/caracal/felis` (Caracal), `~/caracal/felis-controller`,
`~/caracal/pg` (pgbench scripts), `~/caracal/results`, `~/caracal/bb/benchbase-postgres`.

1. Packages: `clang lld libc++-dev libc++abi-dev scons git openjdk-11-jdk-headless postgresql-16`;
   Mill 0.10.15 for the controller.
2. Build Caracal. libc++ 18 removed `std::unary_function`, which Masstree uses, so add a define
   (SConstruct accepts one flag per variable):
   `scons . -j6 BUILD_TYPE=release CCFLAGS="-D_LIBCPP_ENABLE_CXX17_REMOVED_UNARY_BINARY_FUNCTION" CXXFLAGS="-fno-pie" LINKFLAGS="-no-pie"`
3. Build felis-controller (https://github.com/uoft-felis/felis-controller, tested at commit `ec7bbfa`)
   with JDK 11: `mill FelisController.assembly`. Copy `config.local.json` (single node) next to it and
   start it with `start-controller.sh`.
4. Huge pages: Caracal allocates fixed memory pools from huge pages. YCSB needs about 1664 2-MB
   pages with `-Xmem512M`; TPC-C at 8 warehouses needs about 2816. Set `vm.nr_hugepages` at boot
   (`/etc/sysctl.d/`), since memory fragments after boot. `-Xcpu` must be a multiple of 8.
5. Run one test: `run-caracal.sh /abs/path/log -w ycsb -Xcpu8 -Xmem512M -XYcsbTableSize10000 -XYcsbSkewFactor90`.
   Use an absolute log path. The skew factor is an integer percent (90 = 0.9; "0.9" is read as 0).
6. PostgreSQL data and key sequences: `pg_setup.sh`, then `pg_keys_setup.sh`, which uses
   `gen_keys.py` (a reimplementation of Caracal's Zipfian key generator and key rules).
7. BenchBase for PostgreSQL needs Java 23+ (JDK 25 works): build with
   `./mvnw clean package -P postgres -DskipTests -Dfmt.skip=true` after removing `-Werror` from
   `pom.xml`. `bb_tpcc.sh` reads the database password from `~/caracal/.pgpw`.

The first run after building is slower (cold start), so each grid discards a warm-up run.
