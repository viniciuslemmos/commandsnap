#!/bin/bash
# Builds, bundles and signs build/CommandSnap.app for local use.
# To choose the certificate: SIGN_IDENTITY="..." scripts/build-app.sh
#
# scripts/release.sh sets these for the builds that go to users:
#   UNIVERSAL=1        builds for Apple silicon and Intel
#   FEED_URL, PUBLIC_KEY   turn on automatic updates
#   TIMESTAMP=1        adds Apple's secure timestamp, required for notarization
set -euo pipefail
cd "$(dirname "$0")/.."

options=(-c release)
if [[ -n "${UNIVERSAL:-}" ]]; then options+=(--arch arm64 --arch x86_64); fi
swift build "${options[@]}" --product CommandSnap
binary="$(swift build "${options[@]}" --show-bin-path)/CommandSnap"

app="build/CommandSnap.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp "$binary" "$app/Contents/MacOS/CommandSnap"
cp LICENSE "$app/Contents/Resources/LICENSE"
cp Resources/MenuBarIcon.svg "$app/Contents/Resources/MenuBarIcon.svg"

# The number of commits always grows, which is how updates tell which build is newer.
info="$app/Contents/Info.plist"
cp Resources/Info.plist "$info"
plutil -replace CFBundleVersion -string "${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}" "$info"
if [[ -n "${FEED_URL:-}" && -n "${PUBLIC_KEY:-}" ]]; then
    plutil -replace SUFeedURL -string "$FEED_URL" "$info"
    plutil -replace SUPublicEDKey -string "$PUBLIC_KEY" "$info"
fi

# Sparkle, without the parts only sandboxed apps and developers need.
sparkle=".build/artifacts/sparkle/Sparkle"
framework="$app/Contents/Frameworks/Sparkle.framework"
ditto "$sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$framework"
for part in XPCServices Headers PrivateHeaders Modules; do
    rm -rf "${framework:?}/$part" "$framework/Versions/B/$part"
done
cp "$sparkle/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE"
if ! otool -l "$app/Contents/MacOS/CommandSnap" | grep -q "@executable_path/../Frameworks"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$app/Contents/MacOS/CommandSnap" 2>/dev/null
fi

# Translations (en, pt-BR and es).
for catalog in Resources/*.xcstrings; do
    xcrun xcstringstool compile "$catalog" --output-directory "$app/Contents/Resources"
done

# Actions for the Shortcuts app. Xcode does this for its projects; here, from the only file that has any.
intents="build/intents"
mkdir -p "$intents"
toolchain="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
echo '["AppIntent", "AppEnum"]' > "$intents/protocols.json"
echo "$PWD/Sources/CommandSnap/Intents.swift" > "$intents/sources.txt"
echo "$PWD/$intents/Intents.swiftconstvalues" > "$intents/values.txt"
xcrun swiftc -c -module-name CommandSnap -swift-version 6 -default-isolation MainActor -parse-as-library \
    -sdk "$sdk" -target arm64-apple-macos14.0 -emit-const-values-path "$intents/Intents.swiftconstvalues" \
    -Xfrontend -const-gather-protocols-file -Xfrontend "$intents/protocols.json" \
    Sources/CommandSnap/Intents.swift -o "$intents/Intents.o"
xcrun appintentsmetadataprocessor --output "$app/Contents/Resources" --toolchain-dir "$toolchain" --sdk-root "$sdk" \
    --module-name CommandSnap --xcode-version "$(xcodebuild -version | awk '/Build/ {print $3}')" \
    --platform-family macOS --deployment-target 14.0 --target-triple arm64-apple-macos14.0 \
    --source-file-list "$intents/sources.txt" --swift-const-vals-list "$intents/values.txt" --force >/dev/null 2>&1
if ! grep -q CaptureIntent "$app/Contents/Resources/Metadata.appintents/extract.actionsdata"; then
    echo "The actions for the Shortcuts app are missing." >&2
    exit 1
fi

# App icon and accent color (AppIcon.icns and Assets.car).
xcrun actool Resources/Assets.xcassets --compile "$app/Contents/Resources" \
    --app-icon AppIcon --accent-color AccentColor \
    --platform macosx --target-device mac --minimum-deployment-target 14.0 \
    --output-partial-info-plist build/assets-info.plist --errors --warnings >/dev/null

# A stable certificate keeps the Screen Recording permission between builds.
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID Application/ {print $2; exit}')}"
sign=(codesign --force --options runtime)
if [[ -z "$identity" ]]; then
    echo "Warning: no certificate found; using an ad hoc signature. macOS may ask for permission after every build." >&2
    identity="-"
    # The hardened runtime refuses to load a framework without a team, which ad hoc signatures don't have.
    sign=(codesign --force)
fi
if [[ -n "${TIMESTAMP:-}" ]]; then sign+=(--timestamp); else sign+=(--timestamp=none); fi
# From the inside out: each signature covers the ones it contains.
for item in "$framework/Versions/B/Autoupdate" "$framework/Versions/B/Updater.app" "$framework"; do
    "${sign[@]}" --sign "$identity" "$item"
done
# The hardened runtime needs an entitlement to use the microphone.
"${sign[@]}" --entitlements Resources/CommandSnap.entitlements --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
echo "Done: $app"
