#!/bin/bash
# Compila, monta e assina build/CommandSnap.app para uso local.
# Para escolher o certificado: SIGN_IDENTITY="..." scripts/build-app.sh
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

# Ícone do app e cor de destaque (AppIcon.icns e Assets.car).
xcrun actool Resources/Assets.xcassets --compile "$app/Contents/Resources" \
    --app-icon AppIcon --accent-color AccentColor \
    --platform macosx --target-device mac --minimum-deployment-target 14.0 \
    --output-partial-info-plist build/assets-info.plist --errors --warnings >/dev/null

# Um certificado estável mantém a permissão de Gravação de Tela entre compilações.
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID Application/ {print $2; exit}')}"
if [[ -z "$identity" ]]; then
    echo "Aviso: sem certificado; usando assinatura local. O macOS pode pedir a permissão a cada compilação." >&2
    identity="-"
fi
codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
codesign --verify --strict "$app"
echo "Pronto: $app"
