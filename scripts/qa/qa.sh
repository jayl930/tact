#!/bin/bash
# Runs a separate copy of Tact ("TactQA", bundle id Kryptic.Tact.QA) against a scratch home folder,
# so QA never touches the real library, settings or audio.
#
#   scripts/qa/qa.sh app <dir>                 build Tact and make <dir>/TactQA.app
#   scripts/qa/qa.sh home <dir> [models-dir]   make <dir>/home; link models from models-dir if given
#   scripts/qa/qa.sh start <dir>               launch TactQA with HOME=<dir>/home (logs to <dir>/app.log)
#                                              With TACT_MOTION_SPEED=0.25 set, motion plays at a quarter
#                                              of its speed; with TACT_REDUCE_MOTION=1, as with Reduce Motion on
#   scripts/qa/qa.sh stop <dir>                quit that copy
#   scripts/qa/qa.sh run <dir> <manifest> <out.json> [timeout]
#                                              queue the manifest, transcribe it, dump the results
set -euo pipefail
cmd=${1:?command}
dir=$(cd "${2:?dir}" 2>/dev/null && pwd || { mkdir -p "$2" && cd "$2" && pwd; })
root=$(cd "$(dirname "$0")/../.." && pwd)
app="$dir/TactQA.app"
home="$dir/home"
qa() { swift run --package-path "$root/Packages/TactKit" -c release tact-qa "$@"; }
pid() { pgrep -f "$app/Contents/MacOS/Tact" || true; }

case $cmd in
app)
    (cd "$root" && xcodegen generate >/dev/null)
    xcodebuild -project "$root/Tact.xcodeproj" -scheme Tact -configuration Release -derivedDataPath "$dir/DD" build -quiet
    rm -rf "$app"
    cp -R "$dir/DD/Build/Products/Release/Tact.app" "$app"
    # As in scripts/release.sh, so what is checked is what is released.
    strip -S -x "$app/Contents/MacOS/Tact" "$app/Contents/XPCServices/TactEngine.xpc/Contents/MacOS/TactEngine"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier Kryptic.Tact.QA" "$app/Contents/Info.plist"
    codesign --force --deep -s - "$app"
    echo "$app"
    ;;
home)
    support="$home/Library/Application Support/Tact"
    mkdir -p "$support"
    if [ -n "${3:-}" ]; then
        for m in "Transcription Models" "Speaker Models"; do
            [ -e "$support/$m" ] || ln -s "$3/$m" "$support/$m"
        done
    fi
    echo "$home"
    ;;
start)
    [ -z "$(pid)" ] || { echo "already running: $(pid)"; exit 0; }
    CFFIXED_USER_HOME="$home" "$app/Contents/MacOS/Tact" >>"$dir/app.log" 2>&1 &
    sleep 2
    echo "started $(pid)"
    ;;
stop)
    p=$(pid)
    # shellcheck disable=SC2086
    [ -z "$p" ] || { kill $p; sleep 2; }
    echo "stopped"
    ;;
run)
    manifest=${3:?manifest}
    out=${4:?out.json}
    "$0" stop "$dir" >/dev/null
    qa seed "$home" "$manifest"
    "$0" start "$dir"
    start=$(date +%s)
    qa wait "$home" "${5:-7200}"
    echo "transcribed in $(( $(date +%s) - start )) s"
    qa dump "$home" "$out"
    ;;
*)
    echo "unknown command $cmd" >&2
    exit 1
    ;;
esac
