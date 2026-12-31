#!/bin/sh
set -eu
cd "$(dirname "$0")"
build=../app/build.noindex
app="$build/Ipi.app"
codesign --verify --strict "$app"
stage=$(mktemp -d "$build/package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/root"
ditto "$app" "$stage/root/Ipi.app"
cp ../LICENSE "$stage/root/LICENSE.txt"
ln -s /Applications "$stage/root/Applications"
printf 'com.veronalabs.ipi.%s' "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" > "$stage/root/.ipi-installer"
hdiutil create -quiet -volname Ipi -srcfolder "$stage/root" -fs HFS+ -format UDZO "$stage/Ipi.dmg"
hdiutil verify -quiet "$stage/Ipi.dmg"
bytes=$(stat -f %z "$stage/Ipi.dmg")
mv "$stage/Ipi.dmg" .
sed -i '' -E "s/[0-9]+ KB download/$(((bytes+500)/1000)) KB download/g" index.html
echo "Ipi.dmg $bytes bytes"
