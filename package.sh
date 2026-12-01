#!/bin/bash
# Package a built bundle as the release asset, deterministically.
#
#   ./package.sh BUNDLE_DIR OUTPUT_DIR
#
# Verifies the bundle (bundle_tool.py verify: checksums, no build-machine paths), then
# writes OUTPUT_DIR/kosmickrisp-<source commit>.tar.gz and a .sha256 beside it
# ("<hex>  <name>"). The same bundle gives the same bytes: sorted entries, mtime from
# provenance.json's source_date_epoch, uid/gid 0, no extended attributes. The tarball's
# SHA-256 is the bundle's identity; AlloyNX pins it.
set -euo pipefail
export COPYFILE_DISABLE=1

fail() { printf 'package: %s\n' "$*" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
[[ $# -eq 2 ]] || fail "usage: $0 BUNDLE_DIR OUTPUT_DIR"
python=${PYTHON:-python3}
bundle=$1 output=$2
[[ -f "$bundle/provenance.json" ]] || fail "$bundle has no provenance.json"
commit=$("$python" -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["source_commit"])' \
    "$bundle/provenance.json")
[[ "$commit" =~ ^[[:xdigit:]]{40}$ ]] || fail "provenance.json has no full source_commit"
"$python" -I "$here/bundle_tool.py" verify "$bundle" "$commit" || fail "the bundle is not valid"
mkdir -p "$output"
name=kosmickrisp-$commit.tar.gz
"$python" -I "$here/bundle_tool.py" pack "$bundle" "$output/$name"
digest=$("$python" -I -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' \
    "$output/$name")
printf '%s  %s\n' "$digest" "$name" > "$output/$name.sha256"
printf '%s  %s\n' "$digest" "$name"
