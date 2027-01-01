#!/bin/bash
# Makes the files for a release in build/release: Tact-v<version>.dmg and appcast.xml.
# Uploads, pushes and publishes nothing; it prints what is left to do at the end.
#
#   scripts/release.sh              signed with "Tact Signing" (or Developer ID, notarized), and for updates
#   scripts/release.sh --dry-run    ad hoc, no update signature
#
# Once per Mac:
#   - dmgbuild, which lays out the disk image's window: pip3 install --user dmgbuild
# Once per Mac, for a real release:
#   - scripts/make-signing-cert.sh, or a "Developer ID Application" certificate (paid Apple Developer
#     account) and xcrun notarytool store-credentials tact
#   - Sparkle's private key in the keychain, the one that goes with SUPublicEDKey in project.yml
#
# Every release must be signed with the same certificate: macOS keeps the microphone and screen
# recording permissions for the certificate. Only Developer ID is notarized; with "Tact Signing"
# people allow Tact in System Settings > Privacy & Security the first time.
set -euo pipefail
cd "$(dirname "$0")/.."

dry=
case "${1:-}" in
    "") ;;
    --dry-run) dry=1 ;;
    *) echo "usage: scripts/release.sh [--dry-run]" >&2; exit 1 ;;
esac
out=build/release
dd=build/release-dd
app=$out/Tact.app
profile=${TACT_NOTARY_PROFILE:-tact}
setting() { sed -n "s/^ *$1: *\"\{0,1\}\([^\"]*\)\"\{0,1\}$/\1/p" "${2:-project.yml}" | head -1; }
version=$(setting MARKETING_VERSION)
build=$(setting CURRENT_PROJECT_VERSION)
dmg=$out/Tact-v$version.dmg
fail() { echo "error: $*" >&2; exit 1; }

# What can be checked before the long part.
[ -d Vendor/transcribe2.xcframework ] || fail "the engine library is missing. Run scripts/build-engine.sh"
# Only the pinned engine is released, whatever T2_COMMIT or T2_SRC built last.
pinned=$(sed -n 's/^T2_COMMIT=[$]{T2_COMMIT-\([0-9a-f]*\)}$/\1/p' scripts/build-engine.sh)
[ -n "$pinned" ] || fail "scripts/build-engine.sh has no T2_COMMIT"
built=$(cat Vendor/ENGINE_COMMIT 2>/dev/null || echo unknown)
[ "$built" = "$pinned" ] || fail "Vendor has engine $built, not $pinned. Run scripts/build-engine.sh"
dmgbuild=$(command -v dmgbuild || ls "$HOME"/Library/Python/*/bin/dmgbuild 2>/dev/null | tail -1 || true)
[ -n "$dmgbuild" ] && [ -x "$dmgbuild" ] || fail "dmgbuild is missing. Run: pip3 install --user dmgbuild"
notes=$(awk -v v="## $version" '$0 == v {on=1; next} /^## / {on=0} on' CHANGELOG.md)
[ -n "${notes//[[:space:]]/}" ] || fail "CHANGELOG.md has nothing under \"## $version\""
if [ -n "$dry" ]; then
    identity=-
else
    [ -z "$(git status --porcelain)" ] || fail "there are uncommitted changes"
    # Sparkle goes by the build number: one that wasn't raised is an update nobody gets.
    last=$(git for-each-ref --count=1 --sort=-v:refname --format='%(refname:short)' 'refs/tags/v*')
    [ -n "$last" ] || fail "there is no release tag to compare the build number with. Run: git fetch --tags"
    released=$(git show "$last:project.yml" | setting CURRENT_PROJECT_VERSION /dev/stdin)
    [ "$build" -gt "$released" ] || fail "build $build is not higher than $released of $last. Raise CURRENT_PROJECT_VERSION in project.yml"
    identity=${TACT_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)}
fi
# The hardened runtime keeps other processes from injecting code into Tact and recording with its
# microphone and screen recording permissions.
sign=(codesign --force --options runtime --sign "$identity")
own="$HOME/Library/Application Support/Tact Signing"
if [ -z "$identity" ]; then
    [ -e "$own/signing.keychain-db" ] || fail "no certificate to sign with. Run scripts/make-signing-cert.sh"
    identity="Tact Signing"
    security unlock-keychain -p "$(cat "$own/password")" "$own/signing.keychain-db"
    sign=(codesign --force --options runtime --sign "$identity" --keychain "$own/signing.keychain-db")
fi
notarize=
case $identity in "Developer ID Application"*)
    notarize=1
    sign+=(--timestamp)
    xcrun notarytool history --keychain-profile "$profile" >/dev/null || fail "notarytool can't sign in with the profile \"$profile\""
    ;;
esac

echo "Building Tact $version ($build)"
rm -rf "$out"
mkdir -p "$out"
xcodegen generate >/dev/null
xcodebuild -project Tact.xcodeproj -scheme Tact -configuration Release -derivedDataPath "$dd" \
    -destination 'generic/platform=macOS' build -quiet
ditto "$dd/Build/Products/Release/Tact.app" "$app"
# The names of functions are a third of the app, and only a debugger reads them. For a crash report they
# stay in the .dSYM files beside the build.
strip -S -x "$app/Contents/MacOS/Tact" "$app/Contents/XPCServices/TactEngine.xpc/Contents/MacOS/TactEngine"

sparkle=$dd/SourcePackages/artifacts/sparkle/Sparkle/bin
if [ -z "$dry" ]; then
    [ "$("$sparkle/generate_keys" -p)" = "$(setting SUPublicEDKey)" ] || fail "the Sparkle key in the keychain is not the one Tact checks updates with"
fi

# Signed again from the inside out: Sparkle's helpers come with no real signature, and Xcode adds the
# debugger's get-task-allow, which notarization refuses.
echo "Signing as $identity"
framework=$app/Contents/Frameworks/Sparkle.framework
"${sign[@]}" "$framework/Versions/B/XPCServices/Installer.xpc"
"${sign[@]}" --preserve-metadata=entitlements "$framework/Versions/B/XPCServices/Downloader.xpc"
"${sign[@]}" "$framework/Versions/B/Autoupdate"
"${sign[@]}" "$framework/Versions/B/Updater.app"
"${sign[@]}" "$framework"
"${sign[@]}" "$app/Contents/XPCServices/TactEngine.xpc"
"${sign[@]}" --entitlements App/Tact.entitlements "$app"

# What would break for other people, not here.
codesign --verify --deep --strict "$app"
info() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Contents/Info.plist"; }
[ "$(info CFBundleShortVersionString) $(info CFBundleVersion)" = "$version $build" ] || fail "the app has another version number"
for binary in "$app/Contents/MacOS/Tact" "$app/Contents/XPCServices/TactEngine.xpc/Contents/MacOS/TactEngine"; do
    [ "$(lipo -archs "$binary")" = arm64 ] || fail "$binary is not arm64"
    ! codesign -d --entitlements - "$binary" 2>/dev/null | grep get-task-allow >/dev/null || fail "$binary lets debuggers attach"
    # Read first: with pipefail, grep -q closing the pipe early would fail codesign.
    details=$(codesign -dv "$binary" 2>&1)
    [[ $details == *"flags="*"runtime"* ]] || fail "$binary is not signed with the hardened runtime"
done

submit() { xcrun notarytool submit "$1" --keychain-profile "$profile" --wait; }
if [ -n "$notarize" ]; then
    echo "Notarizing the app"
    ditto -c -k --keepParent "$app" "$out/Tact.zip"
    submit "$out/Tact.zip"
    xcrun stapler staple "$app"
    rm "$out/Tact.zip"
fi

echo "Making the disk image"
# The window people see: Tact and Applications on either side of the wave mark (scripts/dmg).
"$dmgbuild" -s scripts/dmg/settings.py -D app="$app" -D background=scripts/dmg/background.png Tact "$dmg" >/dev/null
if [ -n "$notarize" ]; then
    "${sign[@]}" "$dmg"
    submit "$dmg"
    xcrun stapler staple "$dmg"
    spctl --assess --type open --context context:primary-signature --verbose "$dmg"
fi

signature=DRY-RUN
[ -n "$dry" ] || signature=$("$sparkle/sign_update" -p "$dmg")
# The notes are headings, lists and plain sentences in Markdown; older Sparkle versions only show HTML.
html=$(sed -E -e 's/&/\&amp;/g' -e 's/</\&lt;/g' <<<"$notes" | awk '
    /^- / { if (!list) print "<ul>"; list = 1; print "<li>" substr($0, 3) "</li>"; next }
    list  { print "</ul>"; list = 0 }
    /^### / { print "<h3>" substr($0, 5) "</h3>"; next }
    NF    { print "<p>" $0 "</p>" }
    END   { if (list) print "</ul>" }')
# Only the newest version: the app reads this from the latest release.
cat >"$out/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Tact</title>
    <item>
      <title>Version $version</title>
      <pubDate>$(LC_ALL=C date '+%a, %d %b %Y %H:%M:%S %z')</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$(info LSMinimumSystemVersion)</sparkle:minimumSystemVersion>
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
      <description><![CDATA[
$html
      ]]></description>
      <enclosure
        url="https://github.com/jayl930/tact/releases/download/v$version/Tact-v$version.dmg"
        length="$(stat -f %z "$dmg")"
        type="application/octet-stream"
        sparkle:edSignature="$signature"
      />
    </item>
  </channel>
</rss>
XML

cat <<DONE

Made $dmg and $out/appcast.xml
Left to do:
  1. Open the disk image on a Mac that never had Tact, and record once.
  2. Publish release v$version of jayl930/tact with both files, marked as the latest release.
DONE
[ -z "$notarize" ] || exit 0
echo "Not notarized: macOS blocks the first launch until it is allowed in System Settings."
