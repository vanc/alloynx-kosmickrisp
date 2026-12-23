# alloynx-kosmickrisp

The patch series AlloyNX carries on top of upstream Mesa's KosmicKrisp (the Vulkan driver
over Metal) to build the KosmicKrisp ICD it bundles on macOS.

AlloyNX needs two features upstream KosmicKrisp does not have yet: **VK_EXT_mesh_shader**
and **sparse residency** (sparse buffers and images). The series takes them from
[saltignefer/kosmickrisp](https://github.com/saltignefer/kosmickrisp), with authorship and
the original commit kept on every pick, plus small compatibility commits for the
Mesa revision below, and a fix for undefined behaviour in the NIR to MSL integer
arithmetic (0024; see below), a fix for occlusion query counts that span render encoders (0025), and
the changes that turn mesh shaders and sparse residency on by default (0026 to 0030; see below).

This repository holds patches, not a Mesa fork. Each patch is meant to go upstream; a
patch leaves this series once Mesa has merged its change.

## Base

`BASE` names the upstream Mesa commit the series applies to:
`afec8ff30389de8a236233b8b4401a1fd9a43a76` from
<https://gitlab.freedesktop.org/mesa/mesa.git>.

## Applying

```sh
git clone --filter=blob:none https://gitlab.freedesktop.org/mesa/mesa.git
./apply.sh mesa
```

`apply.sh` detaches the checkout at the base, applies `patches/` in order with a fixed
committer, and checks the result against `RESULT`: the source tree, and the commit that
follows from it. The same input gives the same commit on every machine, so a build can pin
that commit.

## Building and releasing the bundle

This repository is the producer of the ICD bundle AlloyNX loads; AlloyNX only downloads it.

- `build.sh OUTPUT_DIRECTORY [JOBS]` fetches Mesa at `BASE`, runs `apply.sh`, builds with
  Meson/Ninja and stages the bundle: `libvulkan_kosmickrisp.dylib`, `icd.json`,
  `provenance.json` (Mesa URL and commit, this repository and rev, toolchain and SDK
  versions, no local paths), `SHA256SUMS`, and the licence texts a binary distribution of
  the statically linked LLVM, SPIRV-LLVM-Translator, libclc and SPIRV-Tools needs. It
  refuses a bundle in which any file contains `/Users/` or the builder's home directory
  (`bundle_tool.py verify`).
- `package.sh BUNDLE_DIR OUTPUT_DIR` writes `kosmickrisp-<commit>.tar.gz` and
  `kosmickrisp-<commit>.tar.gz.sha256` deterministically (sorted entries, fixed mtime from
  `SOURCE_DATE_EPOCH`, uid/gid 0, no extended attributes).
- `.github/workflows/bundle.yml` (manual only: Actions tab, or
  `gh workflow run bundle.yml -f tag=k1`) runs both on an Apple Silicon `macos-26`
  runner for an existing tag and creates or updates that tag's GitHub Release with the
  tarball and its `.sha256`; the SHA-256 is in the release notes.
- `tests/test.sh` checks the packaging determinism and the path check (no build, no network).

**A bundle's identity is its tarball's SHA-256.** The `.sha256` of the release asset is
what AlloyNX pins (`KOSMICKRISP_BUNDLE_SHA256` in its `Makefile`); it verifies the tarball
before extracting. Rebuilding a release changes the asset, so re-pin after a rebuild.
Building locally with `build.sh` is for development and evidence, not for the release.

## Series

| # | Patch | Author | Picked from saltignefer/kosmickrisp |
|---|---|---|---|
| 0001 | kk: Add experimental VK_EXT_mesh_shader support | saltis | dba4b7e06e7a |
| 0002 | kk: Ignore conditional rendering in emulated load op clears | saltis | 8d488b63a9fe |
| 0003 | kk: Support multiview with mesh shaders | saltis | 045d3c85e6ba |
| 0004 | kk: Support mesh shader queries | saltis | 2e1a6bfdac92 |
| 0005 | kk: Apply depth transforms to mesh shader positions | saltis | 54b8dbdd7f5e |
| 0006 | kk: Stage mesh outputs in device memory when they do not fit | saltis | 5e0760ecdef3 |
| 0007 | kk: Keep packed 16-bit mesh outputs | saltis | e60cd01138a9 |
| 0008 | nir/opt_varyings: Treat mesh outputs stored in loops as varying | saltis | c37bbc7f32d2 |
| 0009 | kk: Pass clip and cull distances from mesh to fragment shaders | saltis | 2059e7482e82 |
| 0010 | kk: Fix subgroup size and mesh shader limits | saltis | 013b2f1b4bbc |
| 0011 | kk: Nudge mesh line vertices off diamond corner ties | saltis | d487e17e120d |
| 0012 | kk: Launch mesh grids without task shader in chunks | saltis | 58cb5cdd1e88 |
| 0013 | kk: Run task-emitted mesh grids of 2^20 or more groups in a second draw | saltis | 06c7e2f0ddd7 |
| 0014 | kk: Include mesh stages in upstream draw barriers | vanc | AlloyNX compatibility |
| 0015 | kk: Add experimental sparse buffer support | saltis | 5636d96eef80 |
| 0016 | kk: Add experimental sparse image support | saltis | ed75b3c71a0e |
| 0017 | kk: Only request shader atomic usage for storage images | saltis | 93c7b5afa718 |
| 0018 | kk: Split sparse operations into value and residency operations | saltis | a62a569b8ec8 |
| 0019 | kk: Look up storage image residency in a table written at bind time | saltis | ce8c547923f1 |
| 0020 | kk: Advertise shaderResourceResidency | saltis | abf3414bb394 |
| 0021 | kk: Wait for all completion handlers before destroying the device | saltis | 22c81b6e4001 |
| 0022 | kk: Gate placement sparse on the runtime capability | vanc | AlloyNX compatibility |
| 0023 | kk: Flush sparse aliases across intra-encoder barriers | vanc | AlloyNX compatibility |
| 0024 | kk: Compute wrapping integer ops unsigned in MSL | vanc | AlloyNX fix |
| 0025 | kk: Accumulate occlusion results across render encoders | vanc | AlloyNX fix |
| 0026 | kk: Enable sparse binding by default where Metal supports it | vanc | AlloyNX K-1 |
| 0027 | kk: Round only sparse memory to sparse pages | vanc | AlloyNX fix |
| 0028 | kk: Give every device-staging slot one fixed stride | vanc | AlloyNX K-2 |
| 0029 | kk: Report task and mesh in the subgroup stage masks | vanc | AlloyNX K-9 |
| 0030 | kk: Advertise mesh shaders by default on Apple family 9 and later | vanc | AlloyNX K-1 |

## Status

- Sparse residency (0026) and mesh shaders (0030) are on by default, with no environment
  variable, where the device supports them: placement sparse (Apple7 Macs, macOS 26.4 or
  later) and Apple family 9 or later. `MESA_KK_EXPERIMENTAL` no longer has `sparse` or
  `mesh_shader`.
- Memory types: with sparse support the driver reports two identical memory types. Sparse
  buffers and images list only the second as the type they bind (0027); only heaps of that
  type are rounded to the 64 KiB sparse page, so other memory no longer pays for it.
  Binding memory of the other type to a sparse resource is refused by `vkQueueBindSparse`
  (buffer, opaque image and image binds). Applications must take the type of a sparse
  resource from its `memoryTypeBits`. Imported memory is the sparse type only for a heap this
  driver created as that type (it marks them; Metal cannot report a heap's sparse page
  size): the Metal-handle query leaves the type out for any other heap, the host-pointer
  query always, and importing such memory as that type fails.
- `shaderResourceResidency` is not advertised (0026): Metal reports the sampled residency of
  images with storage usage for the wrong tiles, and a sparse image may have both usages.
  AlloyNX does not use the feature.
- Sparse binding is on wherever Metal reports placement sparse support (Apple7 and later,
  macOS 26.4 or later). Every witness ran on an M4 Max; M1 and M2 are untested.
- Mesh staging slots are 64 KiB apart for every shader (0028), 512 slots in the staging
  buffer. The specification counts at most 32 KiB of outputs (`maxMeshOutputMemorySize`).
  The slot holds more than that count: the clip and cull distances forwarded to the
  fragment shader (at most 8 KiB), a default point size and a cull flag (at most 4 KiB
  each, from alignment), the cull distances (at most 8 KiB), the indices (at most 768
  bytes) and two counters. The sum stays under 64 KiB, and a generated static assertion
  refuses a slot that does not fit. A valid shader of 256 vertices with four vec4 outputs
  and `gl_ClipDistance[8]` that the fragment shader reads counts 28672 bytes by the
  specification and takes a slot of 37648 bytes (witness `limits_clip8b`). The behavioural
  witness never failed with the old per-shader stride, not even with group counts chosen so
  that the tail of one draw lands on the head of the next, so the race is unproven and the
  patch rests on the structural check of the generated code.
- Task and mesh are in both subgroup stage masks (0029), after witnesses of every operation
  the driver reports (vote, ballot, arithmetic, shuffle, quad, clustered, rotate, clustered
  rotate) in compute, task and mesh shaders of 32, 64 and 128 invocations.
- Still open from AlloyNX's review of the series:
  - task-grid ordering and capacity;
  - mesh limits below the Vulkan minimums: `maxMeshOutputComponents` 120 of 128, and
    `maxTaskSharedMemorySize` and `maxTaskPayloadAndSharedMemorySize` 32752 of 32768 each;
  - `maxMeshOutputMemorySize` (32768) does not hold: a valid mesh shader of 256 vertices,
    256 primitives, six vec4 and one vec3 vertex outputs counts as exactly 32768 bytes by
    the specification, and Metal refuses it (33792 bytes against its limit of 32768) at
    pipeline creation. The spec minimum is 32768, so the limit cannot be lowered.
- Settled by witnesses: sparse binds that wait on a timeline value are applied after the
  work that sampled the old mapping (the same bind without the wait is applied before it).
  Unbound sparse reads return zero, with alpha 1 for R8, RG11B10, BC6H and R32_UINT and
  alpha 0 for ASTC 8x8 sRGB.

## Integer wrap fix (0024)

NIR integer add, sub, mul, neg and shl wrap, and its shifts mask the count; the MSL the
driver emitted used signed C++ operators, whose overflow is undefined, and the Metal
compiler exploits that. 0024 does those operations in unsigned arithmetic, masks shift
counts, and prints a typed zero for an undefined scalar source. Known follow-ups it does
not cover: signed divide and remainder of x/0 and INT_MIN/-1, `iabs(INT_MIN)`, 8 and 16 bit
operands, the INT64_MIN literal. It is meant for upstream Mesa.

## Occlusion query fix (0025)

A Metal render encoder resets the visibility counter it writes by default, and anything that
ends the encoder inside an active occlusion query (the compute pass that zeroes a
predicated draw's arguments, for one) starts a new encoder that writes the same slot, so
only the last segment's samples survived. 0025 sets the render pass descriptor's visibility
result type to accumulate (macOS 26), so every segment adds to the slot; the reset and the
slot allocation already zero it before use.

## Maintainer notes

Upstream branches and merge requests are made from this series with `apply.sh`, never from a
development branch: a development branch can carry commit identities that must not be
published, and this series is the reviewed, scrubbed form.

## Licence

These patches modify Mesa and are under the licences of the files they change (see Mesa's
`docs/license.rst`; KosmicKrisp is MIT). Each patch keeps its author's attribution.
