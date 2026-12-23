#!/bin/bash
# Build the KosmicKrisp ICD bundle: Mesa at BASE with patches/ applied (apply.sh), built
# into the relocatable bundle AlloyNX's tests and gates load. CI runs this
# (.github/workflows/bundle.yml); a developer can run it too, for the same bytes' worth
# of evidence, not for the release.
#
#   ./build.sh OUTPUT_DIRECTORY [JOBS]
#
# OUTPUT_DIRECTORY must be absent. The build area is OUTPUT_DIRECTORY-build, kept for its
# evidence (logs, toolchain versions). Output: libvulkan_kosmickrisp.dylib, icd.json
# (library_path relative to it), provenance.json, SHA256SUMS, and the licence texts a
# binary distribution of the statically linked LLVM, SPIRV-LLVM-Translator, libclc and
# SPIRV-Tools needs (LICENSE-*). Mesh shaders and sparse binding are on in the driver where
# the device supports them; no environment variable is involved.
#
# Environment (all optional):
#   MESA_SRC       a local Mesa repository that has BASE's commit (saves the fetch).
#   PATCHES_URL    this repository's URL, for provenance (default: its GitHub URL).
#   PATCHES_REV    the tag or commit being built, for provenance (default: this
#                  checkout's exact tag, else its HEAD).
#   MESON, NINJA, PYTHON, PKG_CONFIG   executables from PATH.
#   VULKAN_SDK     default ~/VulkanSDK/1.4.363.1/macOS.
#   LLVM_PREFIX, SPIRV_LLVM_PREFIX, LIBCLC_PREFIX, BREW_PREFIX   default Homebrew's.
#
# Prerequisites: Apple Silicon macOS, Xcode, Git, Python 3 (pip access for Mako), Meson,
# Ninja, pkg-config, LLVM 23.1, SPIRV-LLVM-Translator 23.1, libclc (LLVM's version),
# Vulkan SDK 1.4.363.1 (its static SPIRV-Tools).
#
# Reproducibility: SOURCE_DATE_EPOCH is the patched commit's time, Mesa's Python modules
# are pinned in a venv of the build area, the toolchain versions are recorded, and
# provenance.json names no local path (bundle_tool.py verify fails a bundle that does).
set -euo pipefail

fail() {
    printf 'build: %s\n' "$*" >&2
    exit 1
}

here=$(cd "$(dirname "$0")" && pwd)
value() { sed -n "s/^$2=//p" "$here/$1"; }

[[ "$#" == 1 || "$#" == 2 ]] || { echo "usage: $0 OUTPUT_DIRECTORY [JOBS]" >&2; exit 2; }
jobs=${2:-4}
[[ "$jobs" =~ ^[1-8]$ ]] || fail "JOBS must be between 1 and 8"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] ||
    fail "This build requires native Apple Silicon macOS"

python=${PYTHON:-python3} meson=${MESON:-meson} ninja=${NINJA:-ninja}
export PKG_CONFIG=${PKG_CONFIG:-pkg-config}
for command_name in "$python" "$meson" "$ninja" "$PKG_CONFIG" git xcrun otool lipo codesign; do
    command -v "$command_name" >/dev/null || fail "Required executable unavailable: $command_name"
done
output_directory=$("$python" -c 'import os,sys; print(os.path.abspath(sys.argv[1]))' "$1")
build_directory="$output_directory-build"
[[ ! -e "$build_directory" && ! -L "$build_directory" ]] || fail "$build_directory must be absent"
[[ ! -e "$output_directory" && ! -L "$output_directory" ]] || fail "$output_directory must be absent"

mesa_url=$(value BASE url)
mesa_base=$(value BASE commit)
commit=$(value RESULT commit)
[[ "$commit" =~ ^[[:xdigit:]]{40}$ && "$mesa_base" =~ ^[[:xdigit:]]{40}$ && -n "$mesa_url" ]] ||
    fail "BASE or RESULT is malformed"
patches_url=${PATCHES_URL:-https://github.com/vanc/alloynx-kosmickrisp}
patches_rev=${PATCHES_REV:-$(git -C "$here" describe --tags --exact-match 2>/dev/null ||
    git -C "$here" rev-parse HEAD)}

sdk=${VULKAN_SDK:-"$HOME/VulkanSDK/1.4.363.1/macOS"}
llvm_prefix=${LLVM_PREFIX:-/opt/homebrew/opt/llvm}
translator_prefix=${SPIRV_LLVM_PREFIX:-/opt/homebrew/opt/spirv-llvm-translator}
libclc_prefix=${LIBCLC_PREFIX:-/opt/homebrew/opt/libclc}
brew_prefix=${BREW_PREFIX:-/opt/homebrew}
for directory in "$sdk" "$llvm_prefix" "$translator_prefix" "$libclc_prefix" "$brew_prefix"; do
    [[ -d "$directory" ]] || fail "Required dependency directory unavailable: $directory"
done
[[ -x "$sdk/bin/vulkaninfo" ]] || fail "VULKAN_SDK must contain bin/vulkaninfo"
sdk_version=$(basename "$(dirname "$sdk")")
[[ "$sdk_version" =~ ^[0-9]+(\.[0-9]+){3}$ ]] ||
    fail "cannot read the SDK version from VULKAN_SDK=$sdk (expected .../<version>/macOS)"
# The licence texts the binary distribution needs; refuse to build without them.
licenses=(
    "LICENSE-LLVM.txt:$llvm_prefix/LICENSE.TXT"
    "LICENSE-SPIRV-LLVM-Translator.txt:$translator_prefix/LICENSE.TXT"
    "LICENSE-libclc.txt:$libclc_prefix/LICENSE.TXT"
    "LICENSE-SPIRV-Tools.txt:$here/licenses/SPIRV-Tools-LICENSE.txt"
)
for entry in "${licenses[@]}"; do
    [[ -f "${entry#*:}" ]] || fail "licence text unavailable: ${entry#*:}"
done
# LLVM 23.1, any patch release: it is linked statically and its version lands in
# provenance.json.
llvm_version=$("$llvm_prefix/bin/llvm-config" --version)
[[ "$llvm_version" == 23.1.* ]] || fail "LLVM 23.1 is required by this build recipe, found $llvm_version"
export PATH="$llvm_prefix/bin:$PATH"
# Prefer the SDK's static SPIRV-Tools over Homebrew's shared libraries.
export PKG_CONFIG_LIBDIR="$sdk/lib/pkgconfig:$translator_prefix/lib/pkgconfig:$libclc_prefix/share/pkgconfig:$brew_prefix/lib/pkgconfig:$brew_prefix/share/pkgconfig"
unset PKG_CONFIG_PATH
[[ "$("$PKG_CONFIG" --modversion LLVMSPIRVLib)" == 23.1.0.0 ]] ||
    fail "SPIRV-LLVM-Translator pkg-config version 23.1.0.0 is required"
[[ "$("$PKG_CONFIG" --modversion libclc)" == "$llvm_version" ]] ||
    fail "libclc $llvm_version (LLVM's own version) is required"
export CMAKE_PREFIX_PATH="$llvm_prefix:$sdk"
CC="$(xcrun --find clang)"
CXX="$(xcrun --find clang++)"
export CC CXX OBJC="$CC" OBJCXX="$CXX"
SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
export SDKROOT MACOSX_DEPLOYMENT_TARGET=26.0
unset CFLAGS CXXFLAGS OBJCFLAGS OBJCXXFLAGS CPPFLAGS LDFLAGS ARCHFLAGS
unset DYLD_LIBRARY_PATH DYLD_FALLBACK_LIBRARY_PATH
[[ "$("$PKG_CONFIG" --modversion SPIRV-Tools)" == 2026.4.1 ]] ||
    fail "SPIRV-Tools 2026.4.1 is required"
spirv_libdir=$("$PKG_CONFIG" --variable=libdir SPIRV-Tools)
for library in SPIRV-Tools SPIRV-Tools-opt SPIRV-Tools-link; do
    [[ -f "$spirv_libdir/lib$library.a" ]] || fail "Static library unavailable: lib$library.a"
done

staging_directory=
cleanup() {
    if [[ -n "$staging_directory" && -d "$staging_directory" ]]; then
        rm -rf -- "$staging_directory"
    fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

mkdir -p "$build_directory/evidence" "$(dirname "$output_directory")"
evidence="$build_directory/evidence"
source_checkout="$build_directory/mesa"
if [[ -n "${MESA_SRC:-}" ]]; then
    git -C "$MESA_SRC" rev-parse --verify "$mesa_base^{commit}" >/dev/null ||
        fail "MESA_SRC=$MESA_SRC does not have $mesa_base"
    git clone --local --no-hardlinks --no-checkout "$MESA_SRC" "$source_checkout" \
        > "$evidence/clone.log" 2>&1
    # --no-checkout leaves the index empty, which apply.sh reads as a dirty tree
    git -C "$source_checkout" checkout -q --detach "$mesa_base" >> "$evidence/clone.log" 2>&1 ||
        fail "checking out $mesa_base failed: $evidence/clone.log"
else
    git init -q "$source_checkout" > "$evidence/clone.log" 2>&1
    git -C "$source_checkout" fetch --depth 1 "$mesa_url" "$mesa_base" \
        >> "$evidence/clone.log" 2>&1 || fail "fetching $mesa_base from $mesa_url failed"
fi
applied=$("$here/apply.sh" "$source_checkout" 2> "$evidence/apply.log") ||
    fail "apply.sh failed: $(cat "$evidence/apply.log")"
[[ "$applied" == "$commit" ]] || fail "apply.sh produced $applied, expected $commit"
[[ "$(git -C "$source_checkout" rev-parse HEAD)" == "$commit" ]] || fail "Source revision mismatch"
[[ -z "$(git -C "$source_checkout" status --porcelain)" ]] || fail "Source checkout is dirty"
SOURCE_DATE_EPOCH="$(git -C "$source_checkout" show -s --format=%ct HEAD)"
export SOURCE_DATE_EPOCH
# Mesa's generators need Mako and PyYAML, and its version checks `packaging` (3.12+ has no
# distutils): pinned, in a venv of the build area, never the user's environment.
venv="$build_directory/python"
"$python" -m venv "$venv" > "$evidence/python.log" 2>&1 || fail "python venv failed"
"$venv/bin/python" -m pip install --disable-pip-version-check --no-input \
    mako==1.4.3 markupsafe==3.0.4 packaging==25.0 pyyaml==6.0.2 >> "$evidence/python.log" 2>&1 ||
    fail "installing Mesa's Python modules failed: $evidence/python.log"
export PATH="$venv/bin:$PATH"
options=(
    --buildtype=release --prefer-static --wrap-mode=nofallback
    -Dplatforms=macos -Dvulkan-drivers=kosmickrisp
    -Dgallium-drivers= -Dopengl=false -Dzstd=disabled
)
printf '%s\n' "${options[@]}" > "$evidence/meson-options.txt"
{
    "$meson" --version
    "$ninja" --version
    "$python" --version
    "$PKG_CONFIG" --version
    # Version lines only: `clang --version` also prints the install directory.
    "$CC" --version | sed -n '1,2p'
    xcrun --sdk macosx --show-sdk-version
    "$llvm_prefix/bin/llvm-config" --version
    "$PKG_CONFIG" --modversion SPIRV-Tools LLVMSPIRVLib libclc
} > "$evidence/toolchain.txt" 2>&1 || fail "toolchain probe failed: $(cat "$evidence/toolchain.txt")"
"$meson" setup "$build_directory/build" "$source_checkout" "${options[@]}" \
    > "$evidence/configure.log" 2>&1 || fail "meson setup failed: $evidence/configure.log"
"$ninja" -C "$build_directory/build" -j "$jobs" \
    src/kosmickrisp/vulkan/libvulkan_kosmickrisp.dylib \
    src/kosmickrisp/vulkan/kosmickrisp_mesa_devenv_icd.aarch64.json \
    > "$evidence/build.log" 2>&1 || fail "ninja failed: $evidence/build.log"
[[ -z "$(git -C "$source_checkout" status --porcelain)" ]] || fail "Build changed source checkout"
driver_directory="$build_directory/build/src/kosmickrisp/vulkan"
built_library="$driver_directory/libvulkan_kosmickrisp.dylib"
manifest="$driver_directory/kosmickrisp_mesa_devenv_icd.aarch64.json"
[[ -f "$built_library" && -f "$manifest" ]] || fail "Expected driver outputs are missing"
[[ "$(lipo -archs "$built_library")" == arm64 ]] || fail "Driver must contain only arm64"
otool -L "$built_library" > "$evidence/dylib-dependencies.txt"
"$python" - "$evidence/dylib-dependencies.txt" <<'PY'
from pathlib import Path
import sys
dependencies = Path(sys.argv[1]).read_text().splitlines()[2:]
unexpected = [
    line.strip().split(" (", 1)[0] for line in dependencies
    if not line.strip().startswith(("/usr/lib/", "/System/Library/"))
]
if unexpected:
    raise SystemExit("Non-system driver dependencies: " + ", ".join(unexpected))
PY
staging_directory=$(mktemp -d "$(dirname "$output_directory")/.kosmickrisp-bundle.XXXXXXXX")
cp "$built_library" "$staging_directory/libvulkan_kosmickrisp.dylib"
cp "$source_checkout/docs/license.rst" "$staging_directory/LICENSE-Mesa.rst"
for entry in "${licenses[@]}"; do
    cp "${entry#*:}" "$staging_directory/${entry%%:*}"
done
"$python" - "$manifest" "$staging_directory/icd.json" <<'PY'
import json, sys
from pathlib import Path
source, destination = map(Path, sys.argv[1:])
manifest = json.loads(source.read_text())
manifest["ICD"]["library_path"] = "./libvulkan_kosmickrisp.dylib"
destination.write_text(json.dumps(manifest, indent=2) + "\n")
PY
codesign --force --sign - "$staging_directory/libvulkan_kosmickrisp.dylib" \
    > "$evidence/codesign.log" 2>&1
codesign --verify --strict "$staging_directory/libvulkan_kosmickrisp.dylib" \
    >> "$evidence/codesign.log" 2>&1
# Identity, part 1 (always): the driver string Mesa compiles in names the pinned commit.
# This needs no GPU, so it holds on a CI VM too.
grep -aq "git-${commit:0:9}" "$staging_directory/libvulkan_kosmickrisp.dylib" ||
    fail "the built driver does not name the pinned source revision git-${commit:0:9}"
# Identity, part 2 (when the host has a Metal device): load it through the SDK's loader
# and read the driver string back. A host without a device (a CI VM may have none) is
# recorded, not failed; a device that answers with another revision is a failure.
env -u VK_ICD_FILENAMES -u VK_ADD_DRIVER_FILES -u VK_INSTANCE_LAYERS \
    DYLD_FALLBACK_LIBRARY_PATH="$sdk/lib" \
    VK_DRIVER_FILES="$staging_directory/icd.json" VK_LOADER_LAYERS_DISABLE='~implicit~' \
    VK_LOADER_DEBUG=driver \
    "$sdk/bin/vulkaninfo" > "$evidence/vulkaninfo.txt" 2> "$evidence/vulkaninfo.stderr" ||
    true
"$python" - "$commit" "$evidence/vulkaninfo.txt" <<'PY'
from pathlib import Path
import sys
commit, output = sys.argv[1:]
driver = [line for line in Path(output).read_text().splitlines() if "driverInfo" in line]
if not driver:
    print("kosmickrisp: no Vulkan device on this host; runtime identity check skipped",
          file=sys.stderr)
elif len(driver) != 1 or ("git-" + commit[:9]) not in driver[0]:
    raise SystemExit("Runtime ICD does not identify the pinned source revision")
PY
"$python" - "$staging_directory" "$evidence" "$commit" "$mesa_url" "$mesa_base" \
    "$patches_url" "$patches_rev" "$sdk_version" <<'PY'
from pathlib import Path
import hashlib, json, os, platform, sys
output, evidence, commit, mesa_url, mesa_base, patches_url, patches_rev, sdk_version = sys.argv[1:]
output, evidence = Path(output), Path(evidence)
record = {
    "source_commit": commit,
    "mesa_url": mesa_url,
    "mesa_base_commit": mesa_base,
    "patches_repository": patches_url,
    "patches_rev": patches_rev,
    "source_date_epoch": os.environ["SOURCE_DATE_EPOCH"],
    "host": platform.platform(),
    "architecture": platform.machine(),
    "vulkan_sdk_version": sdk_version,
    "meson_options": (evidence / "meson-options.txt").read_text().splitlines(),
    "toolchain": (evidence / "toolchain.txt").read_text().splitlines(),
    "dylib_dependencies": (evidence / "dylib-dependencies.txt").read_text().splitlines()[1:],
}
(output / "provenance.json").write_text(json.dumps(record, indent=2) + "\n")
files = sorted(path for path in output.iterdir() if path.is_file())
(output / "SHA256SUMS").write_text("".join(
    hashlib.sha256(path.read_bytes()).hexdigest() + "  " + path.name + "\n" for path in files
))
PY
# No build-machine path or user name may ship.
"$python" -I "$here/bundle_tool.py" verify "$staging_directory" "$commit" ||
    fail "the bundle failed its own check"
# Publish all outputs together on the same filesystem after validation.
"$python" - "$staging_directory" "$output_directory" <<'PY'
import ctypes, os, sys
# macOS SDK sys/stdio.h defines RENAME_EXCL as 0x00000004.
libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
rename_exclusive = libc.renamex_np
rename_exclusive.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint)
rename_exclusive.restype = ctypes.c_int
if rename_exclusive(os.fsencode(sys.argv[1]), os.fsencode(sys.argv[2]), 0x4):
    error = ctypes.get_errno()
    raise OSError(error, os.strerror(error), sys.argv[2])
PY
staging_directory=
printf 'build: bundled KosmicKrisp %s at %s\n' "$commit" "$output_directory"
