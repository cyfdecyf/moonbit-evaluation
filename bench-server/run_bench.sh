#!/usr/bin/env bash
# 用法: source ../env.sh && ./run_bench.sh [moonbit|node|python|all]
set -u
LG=baselines/loadgen/target/release/loadgen
port_free() { ! awk -v p="$1" 'NR>1 && $4=="0A" {split($2,a,":"); if (strtonum("0x"a[2])==p) f=1} END{exit !f}' /proc/net/tcp /proc/net/tcp6 2>/dev/null; }
port_used()  { awk -v p="$1" 'NR>1 && $4=="0A" {split($2,a,":"); if (strtonum("0x"a[2])==p) f=1} END{exit !f}' /proc/net/tcp /proc/net/tcp6 2>/dev/null; }
wait_port()  { for i in $(seq 1 100); do port_used $1 && return 0; sleep 0.1; done; echo "server did not start"; cat $2; return 1; }
stop_srv()   { kill -9 $1 2>/dev/null; wait $1 2>/dev/null; for i in $(seq 1 50); do port_free $2 && return 0; sleep 0.1; done; }
run_case() { # name port pid
  local name=$1 port=$2 pid=$3
  for path in / /json /fib/30; do
    $LG 127.0.0.1:$port $path 1 50 >/dev/null 2>&1   # 预热 1s
    for r in 1 2; do printf "%-8s %-8s %s\n" "$name" "$path" "$($LG 127.0.0.1:$port $path 6 50 2>/dev/null)"; done
  done
  echo "         peak_rss=$(awk '/VmHWM/{print $2" kB"}' /proc/$pid/status)"
}
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$(dirname "$0")"
case "${1:-all}" in
moonbit|all) echo "=== MoonBit native release (moonc 1.0.0-rc1) ==="
  for i in $(seq 1 30); do port_free 8080 && break; sleep 0.2; done
  ./_build/native/release/build/cmd/main/main.exe >/tmp/mb_srv.log 2>&1 & MB=$!; wait_port 8080 /tmp/mb_srv.log && run_case moonbit 8080 $MB; stop_srv $MB 8080 ;;
node|all)    echo "=== Node 22.12 (built-in http) ==="
  for i in $(seq 1 30); do port_free 8081 && break; sleep 0.2; done
  node baselines/server.mjs >/tmp/node_srv.log 2>&1 & ND=$!; wait_port 8081 /tmp/node_srv.log && run_case node 8081 $ND; stop_srv $ND 8081 ;;
python|all)  echo "=== Python 3.14 + aiohttp 3.14 ==="
  for i in $(seq 1 30); do port_free 8082 && break; sleep 0.2; done
  UV_CACHE_DIR="${UV_CACHE_DIR:-$ROOT/.uvcache}" uv run --no-project --python /usr/bin/python3 --with aiohttp python baselines/server.py >/tmp/py_srv.log 2>&1 & PY=$!; wait_port 8082 /tmp/py_srv.log && run_case python 8082 $PY; stop_srv $PY 8082; pkill -9 -f 'baselines/server.py' 2>/dev/null ;;
esac
