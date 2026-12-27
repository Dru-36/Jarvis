#!/bin/bash
IFS=$'\t' read -r u d <<< "$1"; mkdir -p "$(dirname "$d")"; curl -sSfL --retry 4 -o "$d.part" "$u" && mv "$d.part" "$d"
