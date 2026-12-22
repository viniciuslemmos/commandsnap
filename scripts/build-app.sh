#!/bin/bash
# Builds, bundles and signs build/CommandSnap.app for local use.
# To choose the certificate: SIGN_IDENTITY="..." scripts/build-app.sh
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product CommandSnap
binary="$(swift build -c release --show-bin-path)/CommandSnap"

app="build/CommandSnap.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/CommandSnap"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE"
cp Resources/MenuBarIcon.svg "$app/Contents/Resources/MenuBarIcon.svg"

# Translations (en, pt-BR and es).
for catalog in Resources/*.xcstrings; do
    xcrun xcstringstool compile "$catalog" --output-directory "$app/Contents/Resources"
done

# App icon and accent color (AppIcon.icns and Assets.car).
xcrun actool Resources/Assets.xcassets --compile "$app/Contents/Resources" \
    --app-icon AppIcon --accent-color AccentColor \
    --platform macosx --target-device mac --minimum-deployment-target 14.0 \
    --output-partial-info-plist build/assets-info.plist --errors --warnings >/dev/null

# A stable certificate keeps the Screen Recording permission between builds.
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID Application/ {print $2; exit}')}"
if [[ -z "$identity" ]]; then
    echo "Warning: no certificate found; using an ad hoc signature. macOS may ask for permission after every build." >&2
    identity="-"
fi
codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
codesign --verify --strict "$app"
echo "Done: $app"
