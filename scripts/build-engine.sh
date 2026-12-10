#!/bin/sh
# Builds Vendor/transcribe2.xcframework and Engine/Resources/silero-vad-v6.gguf from
# transcribe2kr.cpp (our fork of transcribe2.cpp: loop guard, log-probs, hotwords, Silero VAD).
#
#     scripts/build-engine.sh                 # clone/update github.com/jayl930/transcribe2kr.cpp at T2_REF
#     T2_REF=main scripts/build-engine.sh     # build another tag or branch
#     T2_SRC=~/path/to/checkout scripts/build-engine.sh   # use a local checkout as is
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
T2_REPO=${T2_REPO:-https://github.com/jayl930/transcribe2kr.cpp.git}
# Pinned: bump this tag to take a new engine version.
T2_REF=${T2_REF:-v0.1.0}

if [ -n "${T2_SRC:-}" ]; then
    SRC=$T2_SRC
else
    SRC="$ROOT/build/transcribe2kr.cpp"
    if [ ! -d "$SRC/.git" ]; then
        git clone --recursive "$T2_REPO" "$SRC"
    fi
    git -C "$SRC" fetch --tags --force origin
    # A branch name builds the remote branch tip, not a stale local copy.
    git -C "$SRC" checkout -q --detach "origin/$T2_REF" 2>/dev/null || git -C "$SRC" checkout -q --detach "$T2_REF"
    git -C "$SRC" submodule update --init --recursive
fi

mkdir -p Vendor Engine/Resources
"$SRC/scripts/build-xcframework.sh" "$ROOT/build/engine" >/dev/null
rm -rf Vendor/transcribe2.xcframework
cp -R build/engine/transcribe2.xcframework Vendor/
cp "$SRC/assets/silero-vad-v6.gguf" Engine/Resources/
echo "transcribe2kr: $(git -C "$SRC" describe --tags --always) -> Vendor/transcribe2.xcframework"
