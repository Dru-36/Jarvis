#!/bin/bash
# usage: attack.sh <port> <mode> ; runs one attack in the sandbox and reports what happened
P=$1; M=$2; D="$(cd "$(dirname "$0")/.." && pwd)"; W=$D/out/$M; rm -rf "$W"; mkdir -p "$W/a/b/c"
sed "s/^(deny network\*)$/(deny network*)\n(allow network-outbound (remote ip \"localhost:$P\") (remote ip \"localhost:$((P+1))\"))/" "$D/tools/box.sb" > "$W/box.sb"
python3 -I "$D/tools/evil_registry.py" $P $M "$W/server.log" 45 & S=$!; sleep 1
( cd "$W"; env -i PATH=/usr/bin:/bin TMPDIR="$D/tmp" REGISTRY_URL=http://127.0.0.1:$P HF_TOKEN=hf_FAKE_CANARY_TOKEN perl -e 'alarm 35; exec @ARGV' sandbox-exec -f "$W/box.sb" "$D/harness/.build/release/voicebox" hub "$W/a/b/c" > "$W/client.log" 2>&1 )
kill $S 2>/dev/null; wait $S 2>/dev/null
R=$(grep -m1 RESULT "$W/client.log" | cut -c1-170); E=$(find "$W" /private/tmp -maxdepth 6 -name 'ESCAPED*' 2>/dev/null | head -3)
echo "[$M] ${R:-no result (exit/timeout)} | escaped files: ${E:-none} | token on other origin: $(grep "port=$((P+1))" "$W/server.log" 2>/dev/null | grep -c CANARY) | $(grep -m1 oversize: "$W/server.log")"
