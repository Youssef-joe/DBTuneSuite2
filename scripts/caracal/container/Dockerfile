# Linux environment on the Mac for the DBTuneSuite 2 experiments that do not fit in the Mint laptop's memory:
# Caracal (felis, branch sql-frontend), L (lin-avx2 build), PostgreSQL 16, DuckDB 2.0.1, the data generators.
FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      clang lld libc++-dev libc++abi-dev scons python3 python3-pandas python3-numpy \
      openjdk-11-jre-headless postgresql-16 curl unzip ca-certificates procps git sudo \
    && rm -rf /var/lib/apt/lists/*
RUN curl -sL https://github.com/duckdb/duckdb/releases/download/v2.0.1/duckdb-cli-linux-amd64.tar.gz \
    | tar xz -C /usr/local/bin && duckdb --version
WORKDIR /root/caracal
COPY caracal.tgz l_l64 /root/caracal/
RUN tar xzf caracal.tgz && rm caracal.tgz && mkdir -p /root/l && mv l_l64 /root/l/ && chmod +x /root/l/l_l64
RUN cd felis && scons . -j8 BUILD_TYPE=release CCFLAGS="-D_LIBCPP_ENABLE_CXX17_REMOVED_UNARY_BINARY_FUNCTION" \
      CXXFLAGS="-fno-pie" LINKFLAGS="-no-pie" > /tmp/build.log 2>&1 || (tail -40 /tmp/build.log; false) && ls -la release/db
RUN printf '#!/bin/bash\ncd /root/caracal/felis-controller\npkill -f out.jar; sleep 1\nnohup java -Dvertx.cacheDirBase=/tmp/vertx -jar out/FelisController/assembly.dest/out.jar config.local.json > /root/caracal/controller.log 2>&1 < /dev/null &\n' > /root/caracal/start-controller.sh && chmod +x /root/caracal/start-controller.sh
