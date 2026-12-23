#!/bin/bash
# Creates the installer and the update feed in dist/. Publishes nothing. See docs/RELEASING.md.
#
#   scripts/release.sh              signed with Developer ID and notarized by Apple
#   scripts/release.sh --rehearsal  same steps with the local certificate and without notarization
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "Error: $1" >&2; exit 1; }

rehearsal=""
case "${1:-}" in
    "") ;;
    --rehearsal) rehearsal=1 ;;
    *) fail "unknown option $1" ;;
esac

repository="https://github.com/viniciuslemmos/commandsnap"
version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
notary_profile="${NOTARY_PROFILE:-commandsnap}"
key_file="Resources/sparkle-public-key.txt"

swift package resolve
tools=".build/artifacts/sparkle/Sparkle/bin"

if [[ -n "$rehearsal" ]]; then
    # A throwaway key: a rehearsal never touches the real one.
    [[ -n "${ED_KEY_FILE:-}" && -n "${PUBLIC_KEY:-}" ]] || fail "a rehearsal needs ED_KEY_FILE and PUBLIC_KEY"
    appcast_key=(--ed-key-file "$ED_KEY_FILE")
    public_key="$PUBLIC_KEY"
else
    [[ -z "$(git status --porcelain)" ]] || fail "commit or discard your changes first"
    ! git rev-parse -q --verify "refs/tags/v$version" >/dev/null || fail "version $version already has a tag; change it in Resources/Info.plist"
    SIGN_IDENTITY="$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')"
    [[ -n "$SIGN_IDENTITY" ]] || fail "no Developer ID Application certificate in the keychain"
    export SIGN_IDENTITY TIMESTAMP=1
    xcrun notarytool history --keychain-profile "$notary_profile" >/dev/null 2>&1 \
        || fail "no notarization credentials under the name “$notary_profile”"
    public_key="$("$tools/generate_keys" -p)" || fail "no update key in the keychain; run $tools/generate_keys"
    # Installed apps only accept updates signed with the key they came with.
    [[ -f "$key_file" ]] || fail "save the public key first: echo '$public_key' > $key_file"
    [[ "$(cat "$key_file")" == "$public_key" ]] || fail "the key in the keychain isn't the one in $key_file"
    appcast_key=()
fi

UNIVERSAL=1 PUBLIC_KEY="$public_key" \
    FEED_URL="${FEED_URL:-$repository/releases/latest/download/appcast.xml}" scripts/build-app.sh

staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
chmod 755 "$staging"
ditto build/CommandSnap.app "$staging/CommandSnap.app"
ln -s /Applications "$staging/Applications"

rm -rf dist
mkdir dist
installer="dist/CommandSnap-$version.dmg"
hdiutil create -quiet -volname CommandSnap -srcfolder "$staging" -fs HFS+ -format ULFO "$installer"

if [[ -z "$rehearsal" ]]; then
    codesign --sign "$SIGN_IDENTITY" --timestamp "$installer"
    # Fails if Apple rejects the app; the log is in `xcrun notarytool log`.
    xcrun notarytool submit "$installer" --keychain-profile "$notary_profile" --wait | tee dist/notarization.log
    grep -q "status: Accepted" dist/notarization.log || fail "Apple didn't accept the app; see dist/notarization.log"
    rm dist/notarization.log
    xcrun stapler staple "$installer"
    spctl --assess --type open --context context:primary-signature "$installer"
fi

# Optional release notes, shown in the update window.
if [[ -f "docs/releases/$version.md" ]]; then cp "docs/releases/$version.md" "dist/CommandSnap-$version.md"; fi
"$tools/generate_appcast" ${appcast_key[@]+"${appcast_key[@]}"} --embed-release-notes \
    --link "$repository" --download-url-prefix "${DOWNLOAD_URL:-$repository/releases/download/v$version}/" dist
grep -q "sparkle:edSignature" dist/appcast.xml || fail "the update feed isn't signed"

echo
echo "Ready in dist/:"
ls -lh dist | awk 'NR > 1 {print "  " $NF, $5}'
