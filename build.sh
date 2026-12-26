#!/bin/zsh
# Builds "build/Master Bruce.app". Quit it before rebuilding. Needs macOS 26 and its Command Line Tools or Xcode.
#
#   ./build.sh          the app, after every check has passed
#   ./build.sh tools    "Master Bruce Tools.app" for development: it can be driven from the command line (Tools.swift).
#                       It is another app to macOS, with permissions of its own. Never give it to anyone.
#
# Settings go in a file "build.local", which is not part of the project:
#   SIGN="Developer ID Application: …"   a certificate of yours. macOS then keeps the app's permissions after a rebuild.
#   KEEP_PERMISSIONS=1                   the same without a certificate, but then any program that calls itself by this
#                                        app's identifier gets its permissions too. Only for a Mac you alone develop on.
#   ID="…"                               another identifier
set -e
cd "${0:A:h}"
ID=local.masterbruce SIGN=- KEEP_PERMISSIONS=
[[ -f build.local ]] && source ./build.local

if [[ $1 == tools ]]; then
  swift build -c release --disable-keychain --scratch-path .build/tools --product Alfred -Xswiftc -DTOOLS
  app="build/Master Bruce Tools.app" ID="$ID.tools" binary=.build/tools/release/Alfred
else
  swift build -c release --disable-keychain # the downloads are public
  # Everything that worked before must still work, or the app is not replaced.
  .build/release/alfred-checks > .build/checks.txt || { grep FAIL .build/checks.txt; echo "Not built: a check failed."; exit 1; }
  app="build/Master Bruce.app" binary=.build/release/Alfred
fi

rm -rf "$app/Contents"
mkdir -p "$app"/Contents/{MacOS,Resources}
cp Resources/Alfred.icns LICENSE THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
cp -R Resources/Replies Resources/Voice "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$ID" "$app/Contents/Info.plist"
cp $binary "$app/Contents/MacOS/Alfred"
sign=(--force --sign "$SIGN" --options runtime --entitlements Resources/Alfred.entitlements)
[[ $SIGN == - && -n $KEEP_PERMISSIONS ]] && sign+=(--requirements "=designated => identifier \"$ID\"")
codesign $sign "$app"
echo "Built $PWD/$app"
