#!/usr/bin/env python3
"""Bundle checks and the deterministic tarball (used by build.sh and package.sh).

  bundle_tool.py verify BUNDLE_DIR [COMMIT]
      Refuse a bundle that is not exactly what the loader and the consumer expect:
        - a flat directory of regular files (no symlinks, no subdirectories);
        - icd.json, libvulkan_kosmickrisp.dylib, provenance.json, SHA256SUMS and
          LICENSE-Mesa.rst present;
        - SHA256SUMS lists every other file, exactly once, with the right digest;
        - no file contains "/Users/" or the current home directory (a bundle must not
          carry a build machine's paths or user name);
        - with COMMIT, provenance.json's source_commit is COMMIT.
  bundle_tool.py pack BUNDLE_DIR TARBALL [EPOCH]
      Write TARBALL (.tar.gz) deterministically: entries sorted, mtime EPOCH (default
      provenance.json's source_date_epoch), uid/gid 0 with no names, fixed modes, USTAR
      (no extended attributes), gzip header without a name or time.
"""
import gzip
import hashlib
import json
import os
import sys
import tarfile

REQUIRED = ("icd.json", "libvulkan_kosmickrisp.dylib", "provenance.json", "SHA256SUMS", "LICENSE-Mesa.rst")


def forbidden_strings():
    found = [b"/Users/"]
    home = os.path.expanduser("~")
    if home and home not in ("/", "~"):
        found.append(os.fsencode(home))
    return found


def verify(directory, commit=None):
    problems = []
    names = []
    for entry in sorted(os.listdir(directory)):
        path = os.path.join(directory, entry)
        if os.path.islink(path) or not os.path.isfile(path):
            problems.append(f"{entry}: not a regular file")
        else:
            names.append(entry)
    for name in REQUIRED:
        if name not in names:
            problems.append(f"{name}: missing")
    if problems:
        return problems
    listed = {}
    with open(os.path.join(directory, "SHA256SUMS"), encoding="utf-8") as sums:
        for line in sums.read().splitlines():
            digest, separator, name = line.partition("  ")
            if not separator or name in listed:
                problems.append(f"SHA256SUMS: bad or repeated line {line!r}")
            else:
                listed[name] = digest
    expected = set(names) - {"SHA256SUMS"}
    if set(listed) != expected:
        problems.append(f"SHA256SUMS covers {sorted(listed)}, the files are {sorted(expected)}")
    patterns = forbidden_strings()
    for name in names:
        with open(os.path.join(directory, name), "rb") as handle:
            data = handle.read()
        if name in listed and hashlib.sha256(data).hexdigest() != listed[name]:
            problems.append(f"{name}: does not match SHA256SUMS")
        for pattern in patterns:
            if pattern in data:
                problems.append(f"{name}: contains {pattern.decode(errors='replace')!r}")
    if commit is not None:
        with open(os.path.join(directory, "provenance.json"), encoding="utf-8") as handle:
            recorded = json.load(handle).get("source_commit")
        if recorded != commit:
            problems.append(f"provenance.json: source_commit {recorded!r}, expected {commit!r}")
    return problems


def pack(directory, tarball, epoch=None):
    if epoch is None:
        with open(os.path.join(directory, "provenance.json"), encoding="utf-8") as handle:
            epoch = int(json.load(handle)["source_date_epoch"])
    with open(tarball, "wb") as raw:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw, compresslevel=9, mtime=0) as zipped:
            with tarfile.open(fileobj=zipped, mode="w", format=tarfile.USTAR_FORMAT) as archive:
                for name in sorted(os.listdir(directory)):
                    path = os.path.join(directory, name)
                    info = tarfile.TarInfo(name)
                    info.size = os.path.getsize(path)
                    info.mtime = epoch
                    info.mode = 0o644
                    info.uid = info.gid = 0
                    info.uname = info.gname = ""
                    with open(path, "rb") as handle:
                        archive.addfile(info, handle)


def main(argv):
    if len(argv) >= 3 and argv[1] == "verify" and len(argv) <= 4:
        problems = verify(argv[2], argv[3] if len(argv) == 4 else None)
        for problem in problems:
            print(f"bundle: {problem}", file=sys.stderr)
        return 1 if problems else 0
    if len(argv) in (4, 5) and argv[1] == "pack":
        pack(argv[2], argv[3], int(argv[4]) if len(argv) == 5 else None)
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
