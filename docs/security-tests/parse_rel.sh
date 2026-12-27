#!/bin/bash
cd "$(dirname "$0")/.."; D=$PWD
for i in 0 1 2; do ( env -i PATH=/usr/bin:/bin TMPDIR="$D/tmp" HOME="$D/tmp" perl -e 'alarm 55; exec @ARGV' sandbox-exec -f tools/box.sb harness/.build/release/voicebox parse "$D/cache" "$D/tools/fuzz$i.json" > out/relparse$i.txt 2>&1; echo "exit $?" >> out/relparse$i.txt ) & done; wait; grep -hE 'RESULT|^exit' out/relparse*.txt
