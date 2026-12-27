#!/bin/zsh
# Tests the lock-down rules exactly as they are written in app/Voice/voice.sb, on throwaway copies.
# Usage: lock.sh <voicebox program from harness/> <voice folder> <new empty work folder>
set -u; here=${0:A:h}; prog=${1:A}; voice=${2:A}; w=${3:A}
[[ -d $w && -z "$(ls -A $w)" ]] || { echo "the work folder must exist and be empty"; exit 2 }
app="$w/a b/Fake.app"; v="$w/a b/voice"; own="$w/a b/own"; mkdir -p "$app/Contents/MacOS" "$own"
cp -c $prog "$app/Contents/MacOS/voicebox"; cp -Rc $voice "$v"; echo made-up > "$w/a b/private.txt"
print -r -- '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.fake.test</string></dict></plist>' > "$app/Contents/Info.plist"
print -r -- '[{"id":"a","voice":"bm_george","text":"Two are working."}]' > "$own/l.json"
# the blocked folder is the work folder here, and /Users in the real app
python3 -I -c 'import re,sys; t=open(sys.argv[1]).read(); a="(deny file-read-data (subpath \"/Users\"))"; assert a in t; print(t.replace(a,"(deny file-read-data (subpath \"%s\"))"%sys.argv[2]))' $here/../../app/Voice/voice.sb $w > $w/voice.sb || exit 2
box() { sandbox-exec -D APP="$app" -D VOICE="$v" -D OWN="$own" -D PROGRAM="$1" -f $w/voice.sb "$@" }
speak() { HOME="$own" CFFIXED_USER_HOME="$own" TMPDIR="$own" OFFLINE=1 box "$app/Contents/MacOS/voicebox" speak "$v" "$own/l.json" "$own" > "$own/$1.out" 2> "$own/$1.err"
  ms=$(grep -o 'ready in [0-9]*' "$own/$1.out" | grep -o '[0-9]*$'); [[ -n "$ms" && $ms -lt $2 && -s "$own/a.wav" ]] && ! grep -q NSBundle "$own/$1.out" && echo "PASS he speaks, $1 start, $ms ms" || echo "FAIL $1 start (${ms:-never ready})" }
refused() { local what=$1; shift; box "$@" >/dev/null 2>&1 && echo "FAIL $what was allowed" || echo "PASS $what is refused" }
nc -z -G 4 1.1.1.1 443 >/dev/null 2>&1 && echo "PASS the internet works without the rules" || echo "NOTE no internet here, so that check proves nothing"
refused "the internet" /usr/bin/nc -z -G 4 1.1.1.1 443
refused "reading a private file" /bin/cat "$w/a b/private.txt"
refused "starting another program" /usr/bin/env /bin/ls /
refused "writing into the app" /usr/bin/touch "$app/planted"
refused "writing to the shared temp folder" /usr/bin/touch /private/tmp/jarvis-lock-test
refused "opening another app" /usr/bin/open -g -a Calculator
speak first 40000; speak later 2000
