#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${TEAM:?Set TEAM to the Apple development team}"
: "${DEVICE:?Set DEVICE to the paired phone UDID}"
: "${BUNDLE:?Set BUNDLE to your stable personal app ID}"
[[ "$TEAM" =~ ^[A-Z0-9]{10}$ && "$BUNDLE" =~ ^[a-zA-Z0-9.-]+$ ]] || exit 2
umask 077
out="$PWD/build"
mkdir -p "$out"
tmp=$(mktemp -d "$out/release.XXXXXX")
cat > "$tmp/Personal.xcconfig" <<CONF
DEVELOPMENT_TEAM = $TEAM
CODE_SIGN_STYLE = Automatic
ID_RunesIOS = $BUNDLE
ID_RunesActivity = $BUNDLE.activity
PRODUCT_BUNDLE_IDENTIFIER = \$(ID_\$(TARGET_NAME))
CONF
swiftc RunesIOS/Rotary/DialMath.swift Tests/DialTests.swift -o "$tmp/check"
"$tmp/check"
swiftc RunesIOS/Session/Models.swift RunesIOS/Protocol/Wire.swift RunesIOS/Persistence/IdentityStore.swift RunesIOS/Rotary/DialMath.swift RunesIOS/Authentication/IdentityTransfer.swift Tests/LinuxImportTests.swift -o "$tmp/import-check"
"$tmp/import-check"
xcodebuild -project RunesIOS.xcodeproj -scheme RunesIOS -configuration Release \
    -sdk iphoneos -destination "platform=iOS,id=$DEVICE" -derivedDataPath "$out/Derived" \
    -xcconfig "$tmp/Personal.xcconfig" -allowProvisioningUpdates build
app="$out/Derived/Build/Products/Release-iphoneos/RunesIOS.app"
plugin="$app/PlugIns/RunesActivity.appex"
verify() {
    local path="$1" id="$2"
    [[ "$(plutil -extract CFBundleIdentifier raw "$path/Info.plist")" == "$id" ]]
    codesign --verify --strict "$path"
    security cms -D -i "$path/embedded.mobileprovision" > "$tmp/profile.plist"
    plutil -extract ProvisionedDevices xml1 -o - "$tmp/profile.plist" | grep -Fi "$DEVICE" >/dev/null
    plutil -extract ExpirationDate raw "$tmp/profile.plist"
}
verify "$plugin" "$BUNDLE.activity"
verify "$app" "$BUNDLE"
mkdir "$tmp/Payload"
ditto "$app" "$tmp/Payload/RunesIOS.app"
(cd "$tmp" && ditto -c -k --keepParent Payload Runes.ipa && unzip -tq Runes.ipa)
mv "$tmp/Runes.ipa" "$out/Runes.ipa"
echo "Verified $out/Runes.ipa"
if [[ "${1:-}" == --install ]]; then
    xcrun devicectl device install app --device "$DEVICE" "$app"
    xcrun devicectl device process launch --device "$DEVICE" "$BUNDLE"
fi
