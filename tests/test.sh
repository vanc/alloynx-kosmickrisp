#!/bin/bash
# Self-tests for package.sh (determinism) and bundle_tool.py verify (the path check and
# the checksum rules). No Mesa build, no network. Run: tests/test.sh
set -uo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fails=0
check() { if [[ "$1" == ok ]]; then echo "ok   $2"; else echo "FAIL $2"; fails=$((fails + 1)); fi; }
tool() { python3 -I "$root/bundle_tool.py" "$@"; }

# make_bundle DIR [provenance extra text]: a valid flat bundle.
make_bundle() {
    local d=$1
    mkdir -p "$d"
    printf 'dylib bytes\n' > "$d/libvulkan_kosmickrisp.dylib"
    printf '{"ICD": {"library_path": "./libvulkan_kosmickrisp.dylib"}}\n' > "$d/icd.json"
    printf 'licence\n' > "$d/LICENSE-Mesa.rst"
    printf '{"source_commit": "%s", "source_date_epoch": "1795920084", "note": "%s"}\n' \
        9682ba7081b6cfa7903702c254125d5dc3f5642a "${2:-clean}" > "$d/provenance.json"
    (cd "$d" && for f in $(ls | sort); do shasum -a 256 "$f"; done | sed 's/ \*/  /; s/  \([^ ]*\)$/  \1/' > "$work/sums.tmp")
    mv "$work/sums.tmp" "$d/SHA256SUMS"
}
commit=9682ba7081b6cfa7903702c254125d5dc3f5642a

make_bundle "$work/good"
tool verify "$work/good" "$commit" 2>/dev/null && check ok "a clean bundle verifies" || check no "a clean bundle verifies"

# Determinism: same bytes from the same bundle, a copy with other mtimes, another directory.
cp -R "$work/good" "$work/copy"; touch -t 200001010000 "$work/copy"/*
"$root/package.sh" "$work/good" "$work/o1" >/dev/null 2>&1
sleep 1; touch "$work/good"/*
"$root/package.sh" "$work/copy" "$work/o2" >/dev/null 2>&1
name=kosmickrisp-$commit.tar.gz
if [[ -f "$work/o1/$name" ]] && cmp -s "$work/o1/$name" "$work/o2/$name" &&
   cmp -s "$work/o1/$name.sha256" "$work/o2/$name.sha256"; then
    check ok "packaging twice gives the same bytes, whatever the file mtimes"
else check no "packaging twice gives the same bytes, whatever the file mtimes"; fi
want=$(shasum -a 256 "$work/o1/$name" | cut -d' ' -f1)
[[ "$(cat "$work/o1/$name.sha256")" == "$want  $name" ]] &&
    check ok "the .sha256 file is the tarball's digest" || check no "the .sha256 file is the tarball's digest"
python3 -I - "$work/o1/$name" > "$work/entries" <<'PY'
import sys, tarfile
t = tarfile.open(sys.argv[1])
ms = t.getmembers()
names = [m.name for m in ms]
ok = names == sorted(names) and all(
    m.uid == 0 and m.gid == 0 and m.uname == "" and m.mtime == 1795920084 and not m.pax_headers
    and m.isreg() for m in ms)
print("ok" if ok and len(ms) == 5 else "bad " + repr([(m.name, m.uid, m.mtime) for m in ms]))
PY
[[ "$(cat "$work/entries")" == ok ]] && check ok "entries sorted, uid/gid 0, fixed mtime, no extended headers" ||
    check no "entries sorted, uid/gid 0, fixed mtime, no extended headers: $(cat "$work/entries")"

# The path check.
make_bundle "$work/user" "built in /Users/someone/work"
"$root/package.sh" "$work/user" "$work/o3" >/dev/null 2>&1 && check no "provenance naming /Users/ is refused" ||
    check ok "provenance naming /Users/ is refused"
make_bundle "$work/dylib"; printf 'x /Users/runner/mesa/src y\n' >> "$work/dylib/libvulkan_kosmickrisp.dylib"
(cd "$work/dylib" && for f in $(ls | grep -v SHA256SUMS | sort); do shasum -a 256 "$f"; done | sed 's/ \*/  /' > SHA256SUMS)
tool verify "$work/dylib" 2>/dev/null && check no "a dylib embedding /Users/ is refused (sums valid)" ||
    check ok "a dylib embedding /Users/ is refused (sums valid)"
make_bundle "$work/home" "built in /home/builder/x"
HOME=/home/builder tool verify "$work/home" 2>/dev/null && check no "the home directory is refused" ||
    check ok "the home directory is refused"
HOME=/home/other tool verify "$work/home" 2>/dev/null && check ok "another user's home path is not a false positive" ||
    check no "another user's home path is not a false positive"

# Checksum and layout rules.
cp -R "$work/good" "$work/tamper"; printf 'x' >> "$work/tamper/icd.json"
tool verify "$work/tamper" 2>/dev/null && check no "a tampered file is refused" || check ok "a tampered file is refused"
cp -R "$work/good" "$work/extra"; printf 'x' > "$work/extra/extra.bin"
tool verify "$work/extra" 2>/dev/null && check no "an unlisted file is refused" || check ok "an unlisted file is refused"
cp -R "$work/good" "$work/link"; cp "$work/good/LICENSE-Mesa.rst" "$work/target.rst"; rm "$work/link/LICENSE-Mesa.rst"; ln -s "$work/target.rst" "$work/link/LICENSE-Mesa.rst"  # same bytes: only the symlink rule can refuse it
tool verify "$work/link" 2>/dev/null && check no "a symlink is refused" || check ok "a symlink is refused"
tool verify "$work/good" 0000000000000000000000000000000000000000 2>/dev/null &&
    check no "a different source_commit is refused" || check ok "a different source_commit is refused"

[[ "$fails" == 0 ]] || { echo "$fails failed"; exit 1; }
