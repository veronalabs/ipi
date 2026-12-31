#!/bin/sh
set -eu
cd "$(dirname "$0")"
export PATH="$HOME/.blood/bin:$PATH"
app=build.noindex/Ipi.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" ../site/icons
swift -module-cache-path "$PWD/build.noindex/swift-modules" assets/icons.swift
for icon in mono; do
  iconutil -c icns "build.noindex/$icon.iconset" -o "build.noindex/$icon.icns"
done
blood build -o "$app/Contents/MacOS/ipi"
cp Info.plist "$app/Contents/"
cp ../site/veronalabs.svg "$app/Contents/Resources/veronalabs.svg"
cp build.noindex/mono.icns "$app/Contents/Resources/Ipi.icns"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
