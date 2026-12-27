#!/bin/bash
cd "$(dirname "$0")/.."; D=$PWD
box(){ t=$1; shift; env -i PATH=/usr/bin:/bin TMPDIR="$D/tmp" HOME="$D/tmp" OFFLINE=1 perl -e 'alarm shift; exec @ARGV' "$t" sandbox-exec -f tools/box.sb "$@"; }
( box 60 harness/.build/release/voicebox speak "$D/cache" "$D/tools/lines.json" "$D/out" 2>&1 | grep -E 'ready|synth|RESULT' > out/offline.txt ) &
for i in 0 1 2; do ( box 85 harness-asan/.build/debug/voicebox fuzz "$D/cache" "$D/tools/fuzz$i.json" > out/fuzz$i.txt 2>&1; echo "exit $?" >> out/fuzz$i.txt ) & done; wait
echo "== offline (all network denied)"; cat out/offline.txt
for i in 0 1 2; do echo "== fuzz slice $i"; grep -E 'RESULT|^exit|ERROR: Addr|SUMMARY|slow case|Fatal' out/fuzz$i.txt | cut -c1-220; done
