#!/bin/bash
# Apply the patch series to a Mesa checkout and verify the result.
#
#   ./apply.sh MESA_CHECKOUT
#
# MESA_CHECKOUT must be a clean Git checkout of Mesa that contains BASE's commit. The
# script detaches it at BASE, applies patches/ in order with a fixed committer (so the
# resulting commit is the same on every machine), and checks the tree and commit against
# RESULT. It prints the resulting commit on success.
set -euo pipefail

fail() { printf 'apply: %s\n' "$*" >&2; exit 1; }

here=$(cd "$(dirname "$0")" && pwd)
[[ $# -eq 1 ]] || fail "usage: $0 MESA_CHECKOUT"
src=$1
value() { sed -n "s/^$2=//p" "$here/$1"; }
base=$(value BASE commit)
want_tree=$(value RESULT tree)
want_commit=$(value RESULT commit)

git -C "$src" rev-parse --verify -q "$base^{commit}" >/dev/null ||
    fail "$src does not have the base commit $base (fetch it from $(value BASE url))"
[[ -z "$(git -C "$src" status --porcelain)" ]] || fail "$src is not clean"
git -C "$src" checkout -q --detach "$base"

shopt -s nullglob
patches=("$here"/patches/*.patch)
[[ ${#patches[@]} -gt 0 ]] || fail "no patches found"

GIT_COMMITTER_NAME=alloynx-kosmickrisp \
GIT_COMMITTER_EMAIL=588742+vanc@users.noreply.github.com \
    git -C "$src" -c user.name=alloynx-kosmickrisp \
        -c user.email=588742+vanc@users.noreply.github.com \
        -c core.autocrlf=false \
        am -q --committer-date-is-author-date "${patches[@]}" ||
    { git -C "$src" am --abort 2>/dev/null || true; fail "a patch did not apply"; }

tree=$(git -C "$src" rev-parse HEAD^{tree})
commit=$(git -C "$src" rev-parse HEAD)
[[ "$tree" == "$want_tree" ]] || fail "tree $tree, expected $want_tree"
[[ "$commit" == "$want_commit" ]] || fail "commit $commit, expected $want_commit (tree matches)"
printf '%s\n' "$commit"
