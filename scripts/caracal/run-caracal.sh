#!/usr/bin/env bash
# Usage: run-caracal.sh LOGFILE <db args...>   (single node, controller on localhost)
# Starts release/db, waits for "Ready", tells the controller to start, waits for exit.
log="$1"; shift
cd ~/caracal/felis
ulimit -l unlimited
./release/db -c 127.0.0.1:3148 -n host1 -XMaxNodeLimit1 "$@" > "$log" 2>&1 < /dev/null &
pid=$!
for i in $(seq 1 600); do
  grep -q "Ready. Waiting" "$log" && break
  kill -0 $pid 2>/dev/null || { echo "db exited before ready"; tail -20 "$log"; exit 1; }
  sleep 1
done
curl -s -X POST http://127.0.0.1:8666/broadcast/ -d "{\"type\":\"status_change\",\"status\":\"connecting\"}" >/dev/null
for i in $(seq 1 900); do
  grep -q "Throughput" "$log" && break
  grep -qE "Cannot find any memory|Allocation of .* failed" "$log" && { echo "out of memory"; break; }
  kill -0 $pid 2>/dev/null || break
  sleep 1
done
sleep 2
curl -s -X POST http://127.0.0.1:8666/broadcast/ -d "{\"type\":\"status_change\",\"status\":\"exiting\"}" >/dev/null
sleep 3; kill $pid 2>/dev/null; sleep 2; kill -9 $pid 2>/dev/null; wait $pid 2>/dev/null
grep -E "Throughput|Insert / Initialize|error|rror|abort" "$log" | tail -5
