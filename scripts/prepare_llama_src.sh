#!/usr/bin/env bash
# Create (or verify) the patched llama.cpp source tree used by the build scripts.
#
# Checks out one pinned upstream commit, applies the rollup and hardening patches, and
# requires the result to match EXPECTED_TREE, a git hash over every source file. It never
# overwrites a checkout it does not recognise.
#
# Usage: scripts/prepare_llama_src.sh <llama.cpp directory>
#   REAPPLY=1           Recreate the patched tree in an existing, clean checkout
#   ALLOW_UNVERIFIED=1  Build whatever source is already there (for local development)
#
# After changing a patch, update EXPECTED_TREE to the "actual" value printed on mismatch.
set -euo pipefail

UPSTREAM_URL="https://github.com/ggml-org/llama.cpp.git"
BASE_COMMIT="9c6a37dab2ee86d34a054ec69a984fc26c108d56"
EXPECTED_TREE="766a5b7c35bc2793d4143908679574a9533ab161"
BRANCH="qwen4-verified"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PATCHES=(
    "$ROOT_DIR/patches/rollup/qwen4-hyperopt-over-9c6a37dab.patch"
    "$ROOT_DIR/patches/hardening/0001-gate-draft-lora-http-endpoint.patch"
    "$ROOT_DIR/patches/hardening/0002-fix-linux-cuda-build.patch"
)

die() { echo "ERROR: $*" >&2; exit 1; }

[ $# -eq 1 ] || die "usage: $(basename "$0") <llama.cpp directory>"
LLAMA_DIR="$1"
for p in "${PATCHES[@]}"; do
    [ -f "$p" ] || die "missing patch: $p"
done

fresh=0
if [ ! -e "$LLAMA_DIR/.git" ]; then
    if [ -d "$LLAMA_DIR" ] && [ -n "$(ls -A "$LLAMA_DIR")" ]; then
        die "$LLAMA_DIR exists, is not empty and is not a git checkout"
    fi
    mkdir -p "$LLAMA_DIR"
    git init -q "$LLAMA_DIR"
    fresh=1
fi
cd "$LLAMA_DIR"
# An interrupted first run leaves a repository without any commit.
git rev-parse -q --verify HEAD >/dev/null || fresh=1

if [ "$fresh" = 0 ]; then
    dirty="$(git status --porcelain)"
    if [ -z "$dirty" ] && [ "$(git rev-parse 'HEAD^{tree}')" = "$EXPECTED_TREE" ]; then
        echo "Source verified: $EXPECTED_TREE"
        exit 0
    fi
    if [ "${ALLOW_UNVERIFIED:-0}" = 1 ]; then
        echo "WARNING: building UNVERIFIED source at $(git rev-parse --short HEAD) (ALLOW_UNVERIFIED=1)" >&2
        exit 0
    fi
    [ -z "$dirty" ] || die "$LLAMA_DIR has uncommitted changes. Commit or move them, or set ALLOW_UNVERIFIED=1 to build them."
    if [ "${REAPPLY:-0}" != 1 ] && [ "$(git rev-parse HEAD)" != "$BASE_COMMIT" ]; then
        die "$LLAMA_DIR is not the verified source. Set REAPPLY=1 to switch it to branch '$BRANCH', or ALLOW_UNVERIFIED=1 to build it as it is."
    fi
fi

if ! git cat-file -e "$BASE_COMMIT^{commit}" 2>/dev/null; then
    echo "Fetching llama.cpp $BASE_COMMIT ..."
    if [ "$fresh" = 1 ]; then
        git fetch -q --depth 1 "$UPSTREAM_URL" "$BASE_COMMIT"
    else
        git fetch -q "$UPSTREAM_URL" "$BASE_COMMIT"
    fi
fi

git checkout -q -B "$BRANCH" "$BASE_COMMIT"
for p in "${PATCHES[@]}"; do
    echo "Applying ${p#"$ROOT_DIR"/}"
    git apply --index "$p"
done

actual="$(git write-tree)"
if [ "$actual" != "$EXPECTED_TREE" ]; then
    git reset -q --hard "$BASE_COMMIT"
    die "patched source does not match the reviewed version
  expected: $EXPECTED_TREE
  actual:   $actual"
fi
git -c user.name="qwen4-hyperopt" -c user.email="qwen4-hyperopt@localhost" -c commit.gpgsign=false \
    commit -q --no-verify -m "Apply qwen4-hyperopt rollup and hardening patches"
echo "Source verified: $EXPECTED_TREE"
