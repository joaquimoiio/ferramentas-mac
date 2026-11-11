#!/bin/bash
# Compila o MesaTab.app.
#   ./build.sh           só compila (fica em build/MesaTab.app)
#   ./build.sh install   compila, instala em ~/Applications/Utensílios e abre
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="MesaTab"
BUNDLE_ID="com.joaquimoiio.MesaTab"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
DEST="${DEST:-$HOME/Applications/Utensílios}"

if [[ ! -f "$BUILD_DIR/AppIcon.icns" ]]; then
  echo "→ gerando ícone"
  rm -rf "$BUILD_DIR/AppIcon.iconset"
  swift scripts/make-icon.swift "$BUILD_DIR/AppIcon.iconset"
  iconutil -c icns "$BUILD_DIR/AppIcon.iconset" -o "$BUILD_DIR/AppIcon.icns"
fi

echo "→ compilando"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 \
  -target "$(uname -m)-apple-macos14.0" \
  -framework AppKit -framework ApplicationServices -framework ServiceManagement -framework ScreenCaptureKit \
  Sources/*.swift -o "$APP/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$BUILD_DIR/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Assinatura local. O requisito fixo pelo identificador faz o macOS reconhecer
# as novas versões como o mesmo app (sem precisar liberar a Acessibilidade de novo).
codesign --force --sign - --identifier "$BUNDLE_ID" \
  -r="designated => identifier \"$BUNDLE_ID\"" "$APP"
echo "✓ $APP"

if [[ "${1:-}" == "install" ]]; then
  if pgrep -xq "$APP_NAME"; then
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
    for _ in {1..20}; do pgrep -xq "$APP_NAME" || break; sleep 0.25; done
  fi
  mkdir -p "$DEST"
  rm -rf "${DEST:?}/$APP_NAME.app"
  cp -R "$APP" "$DEST/"
  open "$DEST/$APP_NAME.app"
  echo "✓ instalado em $DEST/$APP_NAME.app"
fi
