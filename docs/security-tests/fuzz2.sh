#!/bin/bash
cd "$(dirname "$0")/.."; D=$PWD
(cd harness && swift build -c release --jobs 4 2>&1 | grep -E 'error|Build' | tail -2) & (cd harness-asan && swift build -c debug --sanitize=address --jobs 4 2>&1 | grep -E 'error|Build' | tail -2) & wait
run(){ env -i PATH=/usr/bin:/bin TMPDIR="$D/tmp" HOME="$D/tmp" CAP=60 perl -e 'alarm shift; exec @ARGV' $5 sandbox-exec -f tools/box.sb "$1" $2 "$D/cache" "$D/tools/fuzz$3.json" > "out/$4$3.txt" 2>&1; echo "exit $?" >> "out/$4$3.txt"; }
for i in 0 1 2; do run harness-asan/.build/debug/voicebox parse $i asanparse 100 & done; wait
for i in 0 1 2; do run harness/.build/release/voicebox fuzz $i short 80 & done; wait
run harness-asan/.build/debug/voicebox fuzz 1 asanshort 200; echo finished
