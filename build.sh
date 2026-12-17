#!/bin/bash
# build.sh – baut Calibre-Sync.app aus dem AppleScript-Quelltext
#
# Benutzt nur Bordmittel von macOS (osacompile, codesign, ditto) –
# lokal und im GitHub-Workflow gleichermaßen.
#
#   ./build.sh            Programm bauen        → build/Calibre-Sync.app
#   ./build.sh zip        bauen + ZIP           → build/Calibre-Sync.zip
#   ./build.sh install    bauen + nach $INSTALL_DIR kopieren (Standard: /Applications)
#   ./build.sh clean      build/ löschen
#
# Rechnerspezifische Einstellungen (SIGN_ID, INSTALL_DIR) können in einer Datei
# build.local stehen; sie wird nicht eingecheckt. Siehe README.md.

set -euo pipefail
cd "$(dirname "$0")"

# Lokale Einstellungen dieses Rechners (optional, nicht im Repo)
[ -f build.local ] && . ./build.local

NAME="Calibre-Sync"
SRC="$NAME.applescript"
ICON="$NAME.icns"
BUILD="build"
APP="$BUILD/$NAME.app"
ZIP="$BUILD/$NAME.zip"
INSTALL_DIR="${INSTALL_DIR:-/Applications}"
DEST="$INSTALL_DIR/$NAME.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

# Signatur-Identität: Name eines Codesignatur-Zertifikats im Schlüsselbund.
# Ohne SIGN_ID wird $DEFAULT_SIGN_ID genommen, falls als gültig vorhanden, sonst
# "-" = ad-hoc (Datenschutz-Freigaben gehen dann bei jedem Build verloren).
# SIGN_ID="-" erzwingt ad-hoc.
DEFAULT_SIGN_ID="Calibre-Sync Signing"
if [ -z "${SIGN_ID:-}" ]; then
  SIGN_ID="-"
  # -v: nur gültige (nicht abgelaufene, vertrauenswürdige) Identitäten
  case "$(security find-identity -v -p codesigning 2>/dev/null || true)" in
    *"\"$DEFAULT_SIGN_ID\""*) SIGN_ID="$DEFAULT_SIGN_ID" ;;
  esac
fi
BUNDLE_ID="de.skeeve.calibre-sync"

# Version aus dem letzten Git-Tag "v*": v1.0.0 → 1.0.0; bei Ständen danach z. B.
# 1.0.0-3-gabc1234, mit nicht eingecheckten Änderungen zusätzlich "-dirty".
# Ohne Tag: 0.0.0
VERSION=$(git describe --tags --match 'v[0-9]*' --dirty 2>/dev/null || true)
VERSION="${VERSION#v}"
VERSION="${VERSION:-0.0.0}"

# Dateitypen, die das Programm (wie Calibre) annimmt
UTIS=(org.idpf.epub-container com.adobe.pdf)
EXTS=(epub pdf mobi azw azw3 azw4 kfx prc pdb fb2 fbz lit lrf djvu djv cbz cbr cb7 cbc chm)

build() {
  echo "==> Übersetze $SRC"
  rm -rf "$APP"
  mkdir -p "$BUILD"
  osacompile -o "$APP" "$SRC"

  echo "==> Setze Icon ein"
  # Name der Icon-Datei aus der Info.plist lesen: "applet" oder – bei Skripten
  # mit "on open" – "droplet"
  local ICONFILE
  ICONFILE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIconFile" "$APP/Contents/Info.plist" 2>/dev/null || echo applet)
  cp "$ICON" "$APP/Contents/Resources/${ICONFILE%.icns}.icns"
  # Neuere macOS-Versionen nehmen sonst das Standard-Icon aus Assets.car
  rm -f "$APP/Contents/Resources/Assets.car"
  /usr/libexec/PlistBuddy -c "Delete :CFBundleIconName" "$APP/Contents/Info.plist" 2>/dev/null || true

  local PL="$APP/Contents/Info.plist"
  local PB=/usr/libexec/PlistBuddy

  # Feste Bundle-ID: macOS ordnet Datenschutz-Freigaben (Dateien und Ordner)
  # über Bundle-ID + Signatur zu
  echo "==> Setze Bundle-ID $BUNDLE_ID"
  "$PB" -c "Set :CFBundleIdentifier $BUNDLE_ID" "$PL" 2>/dev/null \
    || "$PB" -c "Add :CFBundleIdentifier string $BUNDLE_ID" "$PL"

  echo "==> Setze Version $VERSION"
  "$PB" -c "Set :CFBundleShortVersionString $VERSION" "$PL" 2>/dev/null \
    || "$PB" -c "Add :CFBundleShortVersionString string $VERSION" "$PL"
  # CFBundleVersion darf nur aus Zahlen und Punkten bestehen
  "$PB" -c "Set :CFBundleVersion ${VERSION%%-*}" "$PL" 2>/dev/null \
    || "$PB" -c "Add :CFBundleVersion string ${VERSION%%-*}" "$PL"

  echo "==> Registriere E-Book-Dateitypen (für „Öffnen mit“)"
  "$PB" -c "Delete :CFBundleDocumentTypes" "$PL" 2>/dev/null || true
  "$PB" -c "Add :CFBundleDocumentTypes array" "$PL"
  # Eintrag 0: Typen mit bekannter UTI
  "$PB" -c "Add :CFBundleDocumentTypes:0 dict" \
        -c "Add :CFBundleDocumentTypes:0:CFBundleTypeName string E-Book" \
        -c "Add :CFBundleDocumentTypes:0:CFBundleTypeRole string Viewer" \
        -c "Add :CFBundleDocumentTypes:0:LSHandlerRank string Alternate" \
        -c "Add :CFBundleDocumentTypes:0:LSItemContentTypes array" "$PL"
  local i=0
  for uti in "${UTIS[@]}"; do
    "$PB" -c "Add :CFBundleDocumentTypes:0:LSItemContentTypes:$i string $uti" "$PL"; i=$((i+1))
  done
  # Eintrag 1: Typen nur über die Dateiendung
  # (eigener Eintrag, da Endungen neben LSItemContentTypes ignoriert würden)
  "$PB" -c "Add :CFBundleDocumentTypes:1 dict" \
        -c "Add :CFBundleDocumentTypes:1:CFBundleTypeName string E-Book" \
        -c "Add :CFBundleDocumentTypes:1:CFBundleTypeRole string Viewer" \
        -c "Add :CFBundleDocumentTypes:1:LSHandlerRank string Alternate" \
        -c "Add :CFBundleDocumentTypes:1:CFBundleTypeExtensions array" "$PL"
  i=0
  for ext in "${EXTS[@]}"; do
    "$PB" -c "Add :CFBundleDocumentTypes:1:CFBundleTypeExtensions:$i string $ext" "$PL"; i=$((i+1))
  done

  # Mit festem Zertifikat behält macOS die Datenschutz-Freigaben über Neu-Builds hinweg.
  # Ad-hoc ("-") ändert die Identität bei jedem Build → Freigaben gehen verloren.
  echo "==> Signiere"
  codesign --force --sign "$SIGN_ID" "$APP"
  codesign --verify "$APP"
  # Tatsächlich verwendete Identität aus der fertigen Signatur lesen
  local SIGINFO SIGNER
  SIGINFO=$(codesign -dvv "$APP" 2>&1)
  case "$SIGINFO" in
    *Signature=adhoc*) SIGNER="ad-hoc (ohne Zertifikat)" ;;
    *) SIGNER=$(sed -n 's/^Authority=//p' <<<"$SIGINFO" | sed -n 1p)
       SIGNER="${SIGNER:-$SIGN_ID}" ;;
  esac
  echo "    signiert mit: $SIGNER"
  touch "$APP"
  echo "    fertig: $APP"
}

zip() {
  build
  echo "==> Packe $ZIP"
  rm -f "$ZIP"
  # ditto erhält Rechte, Symlinks und Signatur des App-Bundles
  ditto -c -k --keepParent "$APP" "$ZIP"
  echo "    fertig: $ZIP"
}

install() {
  build
  echo "==> Installiere nach $DEST"
  if pgrep -fq "$DEST/Contents/MacOS/"; then
    echo "    $NAME läuft gerade – bitte erst beenden." >&2; exit 1
  fi
  mkdir -p "$INSTALL_DIR"
  rm -rf "$DEST"
  ditto "$APP" "$DEST"
  # Launch Services Bescheid geben, damit „Öffnen mit“ das Programm sofort kennt
  "$LSREGISTER" -f "$DEST" 2>/dev/null || true
  echo "    fertig. Falls das Dock noch das alte Icon zeigt: aus dem Dock entfernen und neu hineinziehen."
}

clean() {
  rm -rf "$BUILD"
  echo "build/ gelöscht"
}

case "${1:-build}" in
  build)   build ;;
  zip)     zip ;;
  install) install ;;
  clean)   clean ;;
  *) echo "Aufruf: $0 [build|zip|install|clean]" >&2; exit 2 ;;
esac
