#!/usr/bin/env bash
set -euo pipefail
image=$(realpath "${1:?Path to the v0.11.5 image directory}")
apk=$(realpath "${2:?Path to InputProbe.apk}")
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
gcc -O2 -Iios/include ios/tests/input-test.c ios/tests/limits.c \
    target/debug/libtinydroid_ios.a -Wl,--wrap=mmap -ldl -lm -lpthread -o "$tmp/run"
mkdir "$tmp/data"
timeout 45 "$tmp/run" "$image" "$tmp/data" "$apk"
