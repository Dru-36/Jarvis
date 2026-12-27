#!/bin/bash
# tools/test.sh <Package> [filter]   runs one package's tests without Xcode. JARVIS_JOBS=<n> limits the build jobs
set -euo pipefail
cd "$(dirname "$0")/../$1"
D=/Library/Developer/CommandLineTools/Library/Developer
exec swift test ${JARVIS_JOBS:+-j "$JARVIS_JOBS"} --disable-xctest ${2:+--filter "$2"} -Xswiftc -F -Xswiftc "$D/Frameworks" \
  -Xlinker -F -Xlinker "$D/Frameworks" -Xlinker -rpath -Xlinker "$D/Frameworks" -Xlinker -rpath -Xlinker "$D/usr/lib"
