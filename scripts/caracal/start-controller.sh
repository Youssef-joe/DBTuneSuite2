#!/usr/bin/env bash
# Start felis-controller (single node, localhost). Ports: rpc 3148, http 8666.
cd ~/caracal/felis-controller
pkill -f "assembly.dest/out.jar" 2>/dev/null; sleep 1
nohup /usr/lib/jvm/java-11-openjdk-amd64/bin/java -Dvertx.cacheDirBase=/tmp/felis-vertx \
  -jar out/FelisController/assembly.dest/out.jar config.local.json > ~/caracal/controller.log 2>&1 < /dev/null &
