#!/bin/bash
# Server plus test players in real processes. Usage: tests/net_check.sh [bots] [map] [seconds]
# GODOT = path to the engine. Fails on script errors, missing players or a server that falls behind.
cd "$(dirname "$0")/.." || exit 1
G=${GODOT:-godot}; N=${1:-6}; MAP=${2:-farmland}; T=${3:-20}; PORT=$((28000 + RANDOM % 2000)); D=$(mktemp -d)
timeout $((T + 20)) "$G" --headless --path . -- --server --hosted --port $PORT --map "$MAP" --quit-after $((T + 5)) ${SERVER_ARGS:-} > "$D/server" 2>&1 & S=$!
for _ in $(seq 50); do grep -q "Server ready" "$D/server" && break; grep -q ERROR "$D/server" && break; sleep 0.1; done
timeout $((T + 20)) "$G" --headless --path . -- --bots "$N" ${BOT_ARGS:-} --map "$MAP" --connect 127.0.0.1:$PORT --quit-after "$T" > "$D/bots" 2>&1
kill $S 2>/dev/null; wait $S 2>/dev/null
echo "== $N players on $MAP"; grep RESULT "$D/bots"; grep -E "^(Round|Match)" "$D/server" | tail -${ROUNDS:-6}; grep load: "$D/server" | tail -1
if grep -hE -A3 'SCRIPT ERROR|^ERROR' "$D/server" "$D/bots" | head -20 | grep .; then echo FAIL; exit 1; fi
grep -q "joined=$N/$N" "$D/bots" || { echo "FAIL: not everyone joined"; exit 1; }
echo PASS
