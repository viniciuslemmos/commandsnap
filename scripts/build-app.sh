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

# Um certificado estável mantém a permissão de Gravação de Tela entre compilações.
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID Application/ {print $2; exit}')}"
if [[ -z "$identity" ]]; then
    echo "Aviso: sem certificado; usando assinatura local. O macOS pode pedir a permissão a cada compilação." >&2
    identity="-"
fi
codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
codesign --verify --strict "$app"
echo "Pronto: $app"
