#!/usr/bin/env bash
set -euo pipefail
image=$(realpath "${1:?pass the path to the v0.11.5 image directory}")
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
gcc -O2 -Iios/include ios/tests/app-test.c ios/tests/limits.c \
    target/debug/libtinydroid_ios.a -Wl,--wrap=mmap -ldl -lm -lpthread -o "$tmp/run"
cp ios/tests/probe/Test.apks "$tmp/"
unzip -p "$tmp/Test.apks" base.apk > "$tmp/TLSProbe.apk"
for apk in TLSProbe.apk Test.apks; do
    mkdir "$tmp/data-$apk"
    timeout 120 "$tmp/run" "$image" "$tmp/data-$apk" "$tmp/$apk"
done
