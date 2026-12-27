#!/bin/bash
cd "$(dirname "$0")/.."; D=$PWD
(cd harness && swift build -c release --jobs 5 2>&1 | grep -E 'error|Compiling|Build' | tail -2) & (cd harness-asan && swift build -c debug --sanitize=address --jobs 5 2>&1 | grep -E 'error|Build' | tail -2) & wait
run(){ env -i PATH=/usr/bin:/bin TMPDIR="$D/tmp" HOME="$D/tmp" CAP=$4 perl -e 'alarm shift; exec @ARGV' $5 sandbox-exec -f tools/box.sb "$1" fuzz "$D/cache" "$D/tools/fuzz$2.json" > "out/$3$2.txt" 2>&1; echo "exit $?" >> "out/$3$2.txt"; }
for i in 0 1 2; do run harness/.build/release/voicebox $i rel 100000 60 & done; wait
for i in 0 1; do run harness-asan/.build/debug/voicebox $i asan 160 170 & done; wait; echo finished
