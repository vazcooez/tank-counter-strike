#!/bin/bash
# Real connections: a dropped player comes back to the same team and money, and a wrong password is refused.
# The player leaves during the round, because leaving in the buy phase refunds the purchases.
cd "$(dirname "$0")/.." || exit 1
G=${GODOT:-godot}; PORT=$((24000 + RANDOM % 2000)); D=$(mktemp -d)
"$G" --headless --path . -- --server --hosted --port $PORT --map farmland --password open --buy_seconds 2 --quit-after 45 > "$D/server" 2>&1 & S=$!
for _ in $(seq 80); do grep -q "Server ready" "$D/server" && break; sleep 0.1; done
bots() { timeout 30 "$G" --headless --path . -- --map farmland --connect 127.0.0.1:$PORT "$@" >> "$D/bots" 2>&1; }
bots --bots 1 --first 1 --password open --key me --quit-after 14 & ME=$!
sleep 2
bots --bots 1 --first 0 --password open --key other --quit-after 26 &
wait $ME
bots --bots 1 --first 0 --password open --key me --quit-after 5
bots --bots 1 --password wrong --quit-after 3
kill $S; wait 2>/dev/null
grep -E "join|needs" "$D/server" "$D/bots" | sed 's/^[^:]*://'
ok=1
grep -E "rejoined Blue" "$D/server" | grep -qv "money 4000" || { echo "FAIL: not back on the same team with the money left"; ok=0; }
grep -q "needs a password" "$D/bots" || { echo "FAIL: wrong password was not refused"; ok=0; }
grep -hA3 "SCRIPT ERROR" "$D/server" "$D/bots" && ok=0
[ $ok = 1 ] && echo PASS || exit 1
