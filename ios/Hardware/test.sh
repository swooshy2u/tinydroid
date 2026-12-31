#!/usr/bin/env bash
set -euo pipefail
image=$(realpath "${1:?pass a v0.11.5 image path}")
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp -a "$image" "$tmp/image"
cp ios/Hardware/apple.dex "$tmp/image/system/framework/"
gcc -O2 -Iios/include ios/Hardware/test.c ios/tests/limits.c target/debug/libtinydroid_ios.a -Wl,--wrap=mmap -ldl -lm -lpthread -o "$tmp/check"
fixtures="$PWD/ios/Hardware/fixtures"
mkdir "$tmp/basic" "$tmp/extra"
timeout 60 "$tmp/check" "$tmp/image" "$tmp/basic" "$fixtures/DeviceProbe.apk" "$fixtures/test.jpg"
timeout 60 "$tmp/check" "$tmp/image" "$tmp/extra" "$fixtures/SimulatedGatt.apk" "$fixtures/test.jpg" gatt
