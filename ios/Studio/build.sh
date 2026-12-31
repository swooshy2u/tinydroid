#!/bin/bash
# Run on macOS after building the Release-iphoneos Tinydroid target.
set -euo pipefail
cd "$(dirname "$0")/../.."
app=ios/build/Build/Products/Release-iphoneos/Tinydroid.app
stage=ios/build/Studio
mkdir -p "$stage"
python3 ios/Studio/template.py "$app" ios/Resources/image "$stage/Runtime.td"
xcrun --sdk iphoneos swiftc -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" \
  -target arm64-apple-ios16.0 -swift-version 5 -whole-module-optimization -O \
  -module-name Studio -import-objc-header ios/include/tinydroid_ios.h \
  -parse-as-library ios/Studio/*.swift ios/TinydroidApp/SplitArchive.swift \
  -lz -framework UIKit -framework UniformTypeIdentifiers -framework ImageIO \
  -Xlinker -no_adhoc_codesign -o "$stage/Studio"
python3 ios/Studio/package.py "$stage" ios/build/Tinydroid-Studio.ipa
