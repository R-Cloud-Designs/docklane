#!/bin/bash
# Builds Docklane.app.
#
#   Scripts/build-app.sh                  build, sign, install to /Applications and relaunch
#   UNIVERSAL=1 Scripts/build-app.sh      Apple Silicon + Intel binary
#   INSTALL=0 Scripts/build-app.sh        only produce dist/Docklane.app
#   ZIP=1 INSTALL=0 Scripts/build-app.sh  also produce dist/Docklane.zip (for releases)
#   SIGN_IDENTITY="My Cert" ...           code-signing identity, a name or a SHA-1 (see README)
#   ADHOC=1 ...                           allow an ad-hoc signature when installing
#   NOTARIZE=1 ...                        notarize and staple (needs a Developer ID Application
#                                         identity and a notarytool keychain profile, see README)
#   VERSION=0.2.0 BUILD=3 ...             version numbers
set -euo pipefail
cd "$(dirname "$0")/.."

APP="Docklane"
# Default: the latest release tag reachable from HEAD (v1.2.3 → 1.2.3), so local builds report
# the version they contain and Check for Updates compares correctly.
DEFAULT_VERSION="$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null | sed 's/^v//')"
VERSION="${VERSION:-${DEFAULT_VERSION:-0.0.0}}"
BUILD="${BUILD:-1}"
UNIVERSAL="${UNIVERSAL:-0}"
INSTALL="${INSTALL:-1}"
ZIP="${ZIP:-0}"
SIGN_IDENTITY="${SIGN_IDENTITY:-Docklane Self-Signed}"
NOTARIZE="${NOTARIZE:-0}"
ADHOC="${ADHOC:-0}"
NOTARY_PROFILE="${NOTARY_PROFILE:-docklane}"

if [ "$UNIVERSAL" = "1" ]; then
    swift build -c release --arch arm64 --arch x86_64
    BIN_DIR=".build/apple/Products/Release"
else
    swift build -c release
    BIN_DIR=".build/release"
fi

BUNDLE="dist/$APP.app"
rm -rf "$BUNDLE"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources" "$BUNDLE/Contents/Library/LaunchAgents"
cp Resources/io.github.mertdurukan.docklane.agent.plist "$BUNDLE/Contents/Library/LaunchAgents/"
cp "$BIN_DIR/$APP" "$BUNDLE/Contents/MacOS/$APP"
cp Resources/AppIcon.icns "$BUNDLE/Contents/Resources/"
sed -e "s/<string>VERSION<\/string>/<string>$VERSION<\/string>/" \
    -e "s/<string>BUILD<\/string>/<string>$BUILD<\/string>/" \
    Resources/Info.plist > "$BUNDLE/Contents/Info.plist"

# Localizations: compile the String Catalogs (UI text and Info.plist prompts) into the main
# bundle (en is the source language).
LOC_TMP="$(mktemp -d)"
xcrun xcstringstool compile Localization/Localizable.xcstrings --output-directory "$LOC_TMP" >/dev/null
xcrun xcstringstool compile Localization/InfoPlist.xcstrings --output-directory "$LOC_TMP" >/dev/null
cp -R "$LOC_TMP"/*.lproj "$BUNDLE/Contents/Resources/"
mkdir -p "$BUNDLE/Contents/Resources/en.lproj"
rm -rf "$LOC_TMP"

# Sign with a stable identity when available, so macOS keeps the Accessibility and Screen
# Recording permissions across rebuilds. Otherwise fall back to an ad-hoc signature.
# The hardened runtime is required for notarization; Developer ID signatures get a timestamp.
# SIGN_IDENTITY may be a prefix such as "Developer ID Application", or the SHA-1 of a certificate when
# several have the same name.
FIND="\"$SIGN_IDENTITY"
IS_SHA=0
if [[ "$SIGN_IDENTITY" =~ ^[0-9A-Fa-f]{40}$ ]]; then
    IS_SHA=1
    SIGN_IDENTITY="$(tr a-f A-F <<<"$SIGN_IDENTITY")"
    FIND=" $SIGN_IDENTITY "
fi
if security find-identity -v -p codesigning | grep -F "$FIND" >/dev/null; then
    TIMESTAMP=()
    [[ "$SIGN_IDENTITY" == "Developer ID Application"* ]] && TIMESTAMP=(--timestamp)
    codesign --force --options runtime ${TIMESTAMP[@]+"${TIMESTAMP[@]}"} --sign "$SIGN_IDENTITY" "$BUNDLE"
    echo "Signed with \"$SIGN_IDENTITY\""
else
    [ "$IS_SHA" = "1" ] && { echo "No valid code-signing certificate $SIGN_IDENTITY" >&2; exit 1; }
    [ "$NOTARIZE" = "1" ] && { echo "NOTARIZE=1 needs the \"$SIGN_IDENTITY\" identity" >&2; exit 1; }
    # Installing over a stably signed copy with an ad-hoc one silently breaks its permissions.
    if [ "$INSTALL" = "1" ] && [ "$ADHOC" != "1" ]; then
        echo "No \"$SIGN_IDENTITY\" code-signing identity. Set SIGN_IDENTITY, create the certificate" >&2
        echo "(see README, Keep permissions across rebuilds) or run with ADHOC=1." >&2
        exit 1
    fi
    codesign --force --sign - "$BUNDLE"
    echo "Ad-hoc signed (permissions must be granted again after each rebuild)"
fi

if [ "$NOTARIZE" = "1" ]; then
    ditto -c -k --keepParent "$BUNDLE" "dist/$APP-notarize.zip"
    # Stop on anything but "Accepted" and show Apple's log, instead of stapling nothing.
    RESULT="$(xcrun notarytool submit "dist/$APP-notarize.zip" --keychain-profile "$NOTARY_PROFILE" \
        --wait --output-format json)"
    rm -f "dist/$APP-notarize.zip"
    STATUS="$(/usr/bin/plutil -extract status raw -o - - <<<"$RESULT" 2>/dev/null || echo unknown)"
    SUBMISSION="$(/usr/bin/plutil -extract id raw -o - - <<<"$RESULT" 2>/dev/null || echo "")"
    if [ "$STATUS" != "Accepted" ]; then
        echo "Notarization: $STATUS" >&2
        [ -n "$SUBMISSION" ] && xcrun notarytool log "$SUBMISSION" --keychain-profile "$NOTARY_PROFILE" >&2 || true
        exit 1
    fi
    echo "Notarization: Accepted ($SUBMISSION)"
    xcrun stapler staple "$BUNDLE"
    spctl --assess --type execute --verbose "$BUNDLE"
fi

if [ "$ZIP" = "1" ]; then
    ditto -c -k --keepParent "$BUNDLE" "dist/$APP.zip"
    echo "Wrote dist/$APP.zip"
fi

if [ "$INSTALL" != "1" ]; then
    echo "Built $BUNDLE"
    exit 0
fi

if pgrep -x "$APP" >/dev/null; then
    osascript -e "quit app \"$APP\"" >/dev/null 2>&1 || pkill -x "$APP" || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x "$APP" >/dev/null || break; sleep 0.2; done
fi
rm -rf "/Applications/$APP.app"
cp -R "$BUNDLE" "/Applications/$APP.app"
open "/Applications/$APP.app"
echo "Installed /Applications/$APP.app"
