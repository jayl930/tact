#!/bin/sh
# Builds Vendor/transcribe2.xcframework and Engine/Resources/silero-vad-v6.gguf from
# transcribe2kr.cpp, a fork of transcribe2.cpp with a loop guard, log-probs, hotwords and Silero VAD.
#
#     scripts/build-engine.sh                 # clone/update github.com/jayl930/transcribe2kr.cpp at T2_REF
#     T2_REF=main T2_COMMIT= scripts/build-engine.sh   # build another tag or branch
#     T2_SRC=~/path/to/checkout scripts/build-engine.sh   # use a local checkout as is
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
T2_REPO=${T2_REPO:-https://github.com/jayl930/transcribe2kr.cpp.git}
# Pinned: bump both to take a new engine version. The commit is checked, so a moved tag can't
# change what gets built.
T2_REF=${T2_REF:-aeb7d382fdff699f4df77ed8026b8116f5c0bd91}
T2_COMMIT=${T2_COMMIT-aeb7d382fdff699f4df77ed8026b8116f5c0bd91}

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
    if [ -n "$T2_COMMIT" ] && [ "$(git -C "$SRC" rev-parse HEAD)" != "$T2_COMMIT" ]; then
        echo "error: $T2_REF is not $T2_COMMIT. Set T2_COMMIT= to build another version." >&2
        exit 1
    fi
    git -C "$SRC" submodule update --init --recursive
fi

mkdir -p Vendor Engine/Resources
"$SRC/scripts/build-xcframework.sh" "$ROOT/build/engine" >/dev/null
rm -rf Vendor/transcribe2.xcframework Vendor/ENGINE_COMMIT
cp -R build/engine/transcribe2.xcframework Vendor/
cp "$SRC/assets/silero-vad-v6.gguf" Engine/Resources/
# What scripts/release.sh compares with the pin. A checkout with changes of its own is no commit.
commit=$(git -C "$SRC" rev-parse HEAD 2>/dev/null) || commit=unknown
git -C "$SRC" diff --quiet HEAD 2>/dev/null || commit=$commit-changed
echo "$commit" >Vendor/ENGINE_COMMIT
echo "transcribe2kr: $(git -C "$SRC" describe --tags --always) -> Vendor/transcribe2.xcframework"
