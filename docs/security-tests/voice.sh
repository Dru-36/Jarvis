#!/bin/bash
cd "$(dirname "$0")/.."; D=$PWD; env -i PATH=/usr/bin:/bin TMPDIR="$D/tmp" HOME="$D/tmp" OFFLINE=1 perl -e 'alarm 80; exec @ARGV' sandbox-exec -f tools/box.sb harness/.build/release/voicebox speak "$D/cache" "$D/tools/story.json" "$D/out/story" "$D/tmp/gb.json" 2>&1 | grep -E '^ready|synth|RESULT' | grep -v E5RT
