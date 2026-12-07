#!/bin/bash
set -eo pipefail
cd "$(dirname "$0")"

app="$PWD/dist/InglesEnVivo.app"
module_cache="$PWD/.build/app-module-cache"
mkdir -p "$app/Contents/MacOS" "$module_cache"

xcrun swiftc -swift-version 6 -O -whole-module-optimization \
    -sdk "$(xcrun --show-sdk-path)" -target "$(uname -m)-apple-macosx15.0" \
    -module-cache-path "$module_cache" -module-name InglesEnVivo \
    Sources/InglesEnVivo/*.swift -o "$app/Contents/MacOS/InglesEnVivo"
cp "Resources/Info.plist" "$app/Contents/Info.plist"

# Signing with the same certificate every time keeps the screen-and-audio permission and the Keychain
# access between builds. An ad-hoc signature changes on every build, so macOS asks again each time.
# SIGN_IDENTITY=- forces an ad-hoc signature.
# A revoked certificate still shows up as "valid" in the Keychain, but macOS then reports the app as
# malware, so each candidate is checked and a revoked one is skipped.
sign() { codesign --force --sign "$1" --identifier com.connection.inglesenvivo "$app"; }
if [[ -n "$SIGN_IDENTITY" ]]; then
    sign "$SIGN_IDENTITY"
else
    signed=""
    for identity in $(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/ { print $2 }'); do
        sign "$identity"
        assessment="$(spctl --assess -vvv "$app" 2>&1 || true)"
        if [[ "$assessment" == *REVOKED* ]]; then
            echo "Skipping revoked certificate $identity" >&2
            continue
        fi
        signed="$identity"
        break
    done
    [[ -n "$signed" ]] || sign -
fi
codesign --verify --strict "$app"
printf '%s\n' "$app"
