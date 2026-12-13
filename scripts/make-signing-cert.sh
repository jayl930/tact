#!/bin/bash
# Makes "Tact Signing", a code signing certificate of our own, once per Mac. scripts/release.sh signs
# with it when there is no Developer ID certificate. macOS knows an app by its certificate, so the
# microphone and screen recording permissions stay through updates; an ad hoc signature changes with
# every build and macOS asks again. It is not Apple's: the first launch still needs Open Anyway in
# System Settings > Privacy & Security.
#
# Everything is in ~/Library/Application Support/Tact Signing: a keychain of its own and the password
# that opens it, so signing never asks for anything. Back that folder up. A release signed with
# another certificate makes everyone allow the microphone and screen recording once more.
set -euo pipefail
dir="$HOME/Library/Application Support/Tact Signing"
keychain="$dir/signing.keychain-db"
name="Tact Signing"
if [ -e "$keychain" ]; then
    echo "$keychain is already there"
    exit 0
fi

mkdir -p "$dir"
chmod 700 "$dir"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
openssl rand -hex 24 | tr -d '\n' >"$dir/password"
chmod 600 "$dir/password"
password=$(cat "$dir/password")

openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -subj "/CN=$name" \
    -addext "basicConstraints=critical,CA:false" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" \
    -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>/dev/null

# A keychain of its own keeps the login keychain out of it; it stays off the search list, so no other
# app ever asks to open it.
searched=()
while IFS= read -r line; do
    line=${line#*\"}
    searched+=("${line%\"*}")
done < <(security list-keychains -d user)
security create-keychain -p "$password" "$keychain"
security set-keychain-settings "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$tmp/key.pem" -k "$keychain" -T /usr/bin/codesign >/dev/null
security import "$tmp/cert.pem" -k "$keychain" >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "${searched[@]}"

security find-identity -p codesigning "$keychain" | grep -q "\"$name\"" || { echo "error: $name is not usable for signing" >&2; exit 1; }
echo "Made $name in $dir. Back that folder up."
