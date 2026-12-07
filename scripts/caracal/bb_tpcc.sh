#!/usr/bin/env bash
# Run BenchBase TPC-C on local PostgreSQL 16.
# Usage: bb_tpcc.sh WAREHOUSES TERMINALS SECONDS MODE OUTDIR [ISOLATION]  (MODE: load | run | loadrun;
#        ISOLATION: TRANSACTION_SERIALIZABLE (default) | TRANSACTION_READ_COMMITTED)
# SERIALIZABLE (Caracal is serializable), synchronous_commit=$SC (default off; Caracal has no WAL), mix 45/43/4/4/4.
set -eu
W=$1; T=$2; S=$3; MODE=$4; OUT=$5; ISO=${6:-TRANSACTION_SERIALIZABLE}
BB=~/caracal/bb/benchbase-postgres; PW=$(cat ~/caracal/.pgpw); mkdir -p "$OUT"
CFG="$OUT/tpcc_w${W}_t${T}_${ISO#TRANSACTION_}.xml"
cat > "$CFG" <<XML
<?xml version="1.0"?>
<parameters>
    <type>POSTGRES</type>
    <driver>org.postgresql.Driver</driver>
    <url>jdbc:postgresql://127.0.0.1:5432/tpcc_w${W}?sslmode=disable&amp;ApplicationName=tpcc&amp;reWriteBatchedInserts=true&amp;options=-c%20synchronous_commit%3D${SC:-off}</url>
    <username>youssef</username>
    <password>${PW}</password>
    <reconnectOnConnectionFailure>true</reconnectOnConnectionFailure>
    <isolation>${ISO}</isolation>
    <batchsize>128</batchsize>
    <scalefactor>${W}</scalefactor>
    <terminals>${T}</terminals>
    <works>
        <work>
            <time>${S}</time>
            <rate>unlimited</rate>
            <weights>45,43,4,4,4</weights>
        </work>
    </works>
    <transactiontypes>
        <transactiontype><name>NewOrder</name></transactiontype>
        <transactiontype><name>Payment</name></transactiontype>
        <transactiontype><name>OrderStatus</name></transactiontype>
        <transactiontype><name>Delivery</name></transactiontype>
        <transactiontype><name>StockLevel</name></transactiontype>
    </transactiontypes>
</parameters>
XML
case $MODE in
  load)    flags="--create=true --load=true --execute=false"; createdb tpcc_w$W 2>/dev/null || true ;;
  run)     flags="--execute=true" ;;
  loadrun) flags="--create=true --load=true --execute=true"; createdb tpcc_w$W 2>/dev/null || true ;;
esac
cd $BB
/usr/lib/jvm/java-25-openjdk-amd64/bin/java -Xmx768m -jar benchbase.jar -b tpcc -c "$CFG" $flags -d "$OUT" > "$OUT/bb_w${W}_t${T}_${ISO#TRANSACTION_}_$MODE.log" 2>&1
grep -E "Rate limited|Throughput|requests/sec|Goodput" "$OUT/bb_w${W}_t${T}_${ISO#TRANSACTION_}_$MODE.log" | tail -3 || true
