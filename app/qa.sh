#!/bin/sh
set -eu
cd "$(dirname "$0")"
app=build.noindex/QA.app/Contents
mkdir -p "$app/MacOS" "$app/Resources"
cp Info.plist "$app/"
plutil -replace CFBundleIdentifier -string com.veronalabs.ipi.qa "$app/Info.plist"
plutil -replace CFBundleName -string IpiQA "$app/Info.plist"
cp ../site/veronalabs.svg "$app/Resources/"
cp build.noindex/mono.icns "$app/Resources/Ipi.icns"
clang -DIPI_QA -fobjc-arc -framework AppKit -framework Network -framework SystemConfiguration -framework QuartzCore -framework ServiceManagement -framework UserNotifications native/ipi.m -o "$app/MacOS/ipi"
"$app/MacOS/ipi"
