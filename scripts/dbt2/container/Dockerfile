# All five systems in one Linux container on the Mac (Docker Desktop VM: 8 CPUs, 21.5 GB), for the
# per-machine comparison of PostgreSQL, MySQL, DuckDB, Caracal and L.
# Base: dbtune-linux from scripts/caracal/container/Dockerfile (Caracal, L, PostgreSQL 16, DuckDB 2.0.1).
# Build context (see build.sh): mysql-9.7.4/ (the Linux x86_64 tarball, unpacked), dbtune.cc (felis
# benchmark/dbtune/dbtune.cc with native mode), this folder's my.cnf.
FROM dbtune-linux
RUN apt-get update && apt-get install -y --no-install-recommends python3-pip libaio1t64 libnuma1 libncurses6 bc \
    && ln -sf /usr/lib/x86_64-linux-gnu/libaio.so.1t64 /usr/lib/x86_64-linux-gnu/libaio.so.1 \
    && rm -rf /var/lib/apt/lists/*
RUN pip3 install --break-system-packages -q mysql-connector-python pymysql psycopg2-binary sqlalchemy tqdm duckdb==2.0.1
COPY mysql-9.7.4 /root/dbt/mysql-9.7.4
COPY my.cnf /root/dbt/my.cnf
COPY dbtune.cc /root/caracal/felis/benchmark/dbtune/dbtune.cc
COPY SConstruct /root/caracal/felis/SConstruct
# DuckDB's C library, for the DuckDB and routed front ends (DUCKDB_DIR below).
RUN mkdir -p /root/duckdb_lib && cd /root/duckdb_lib \
    && curl -sSL -o lib.tgz https://github.com/duckdb/duckdb/releases/download/v2.0.1/duckdb-shared-libs-linux-amd64.tar.gz \
    && tar xzf lib.tgz && rm lib.tgz
COPY felis-ignore-mbind.patch /tmp/
# The Docker VM has no mbind: without this patch Caracal aborts at start ("Fail to mbind").
RUN cd /root/caracal/felis && (grep -q FELIS_IGNORE_MBIND mem.cc || git apply -p1 /tmp/felis-ignore-mbind.patch) \
    && (grep -q DbtuneNative opts.h || sed -i 's|  static inline const auto kDbtuneRuns = Option("DbtuneRuns");|&\n  static inline const auto kDbtuneNative = Option("DbtuneNative", false);|' opts.h) \
    && DUCKDB_DIR=/root/duckdb_lib scons . -j8 BUILD_TYPE=release CCFLAGS="-D_LIBCPP_ENABLE_CXX17_REMOVED_UNARY_BINARY_FUNCTION" \
      CXXFLAGS="-fno-pie" LINKFLAGS="-no-pie" > /tmp/build.log 2>&1 || (tail -40 /tmp/build.log; false)
