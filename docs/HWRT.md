# Ray queries on the RT cores

Hardware traversal is **off by default**. On the RTX 5070 (device `10de:2f04`), the opt-in generation-2
encoder supports up to 64 fully active triangles in one geometry and one active instance. On macOS 15.7.7,
the reference ray hit primitive 0 front-facing at exactly `t = 1` in every captured strip from `n02` to `n64`.
Unsupported builds on this path use the software BVH. Other devices and the explicit wide-node experiment retain the provisional encoder.

- `NVK_HWRT_QUERY=1` in the process environment (or in the user's block of `nvrm610.conf`) switches the hardware part on for
  that process: acceleration structures then carry a second part for the RT cores, and ray queries use it.
- `NVMTL_HWRT=1` does the same for the Cyberpunk 2077 profile only (`plugin/nvmtl_app_profile.h`). A user's own
  `NVK_HWRT_QUERY` always wins.
- Unset, nothing in the build or the shaders changes: the software structure and the software walk are what they were.

## What the RT cores answer

One instruction region (`nvk/hwrt/ttu_abi.h`) asks the hardware for **the nearest triangle hit in [tmin, tmax] for an instance
mask**, with every triangle treated as opaque, no culling and no flags. Everything else a ray query needs is built around
that one answer:

| ray-query feature | where it is done |
|---|---|
| nearest opaque triangle | the RT cores |
| non-opaque triangles (any-hit) | the lowering asks again from just past each hit, nearest first, and offers each to the shader |
| ray flags: opaque / no-opaque override, cull opaque, cull no-opaque, cull front, cull back, skip triangles, terminate on first hit | classified in the shader from the hit's facing bit and the instance and geometry flags |
| instance flags: facing-cull disable, flip facing, force opaque, force no-opaque | the same, read from the software instance leaf of the hit's instance |
| geometry flags (opaque) | a per-geometry table beside the structure (`nvk_hwrt_geometry`) |
| procedural boxes (intersection functions) | the existing software walk with SkipTriangles forced on, run after the triangles; skipped when the structure has no boxes |
| transforms, custom index, SBT offset, instance id, triangle vertex positions | the software leaves, found from the hit's instance index and primitive index |

Software traversal remains the fallback in three places: no hardware part in the structure, a layout generation the compiler
does not know, and a top level that contains an instance whose bottom level has no hardware part.

Known limit: two non-opaque triangles at a **bit-identical** distance. The next ask starts one step past the first hit, so
the second is not offered. For opaque triangles this cannot matter (the nearest wins either way). The model test pins the
behaviour so a change shows up.

Not applicable to Metal: `VK_KHR_ray_tracing_pipeline` (NVK does not implement it, and Metal's ray tracing is inline queries
with intersection functions, which the translator already specializes into the query loop (`translator/src/linked_functions.rs`)). Compaction queries and update builds
are not advertised by NVK for software structures either, so there is nothing to carry over; a copy of a finished structure
is supported and rewrites the structure's own address (`mode 1` of `encode_ttu.comp`).

## Where the code is

| file (under `nvk/hwrt/` unless noted) | what |
|---|---|
| `ttu-nak.patch` | NAK: one NIR intrinsic `ttu_query_nv` and one op `OpTtuQuery` encoded as the 15-instruction region |
| `ttu-rq.patch` | NVK: the hybrid ray-query lowering, `nvk_hwrt.h` consumers, the encode pass, build sizes, copy relocation |
| `nvk_hwrt.h`, `nvk_hwrt_layout.h` | appendix and layout constants, shared by C and GLSL; `build/build_nvk.sh` copies them into the Mesa tree |
| `hwrt_model.[ch]`, `hwrt_model_test.c` | the lowering's algorithm in C, against a brute-force reference of the ray-query rules |
| `hwrt_ref.c` | a C port of the encode mapping, a walk over its output, bit-exact against the model |
| `check_ttu_region.py` | judges the machine-code region against the field table below |
| `check_ttu_abi.py`, `test_ttu_abi.c`, `ttu_abi.h`, `data/` | request and result words against recorded device output |
| `hwrt_layout_check.py` | judges recorded structures against the measured rows of the layout table |
| `run_host_tests.sh` | all of the above that need no GPU and no NVK build |
| `run_cpu_checks.sh` | machine-code checks that need a built NVK tree (see below) |
| `probe/hwrt_probe.c`, `probe/hwrt_probe.comp` | the on-card test for the measurement procedure |

NVK patch order (appended to the chain in `docs/HOW-IT-WORKS.md` section 7, applied by `build/build_nvk.sh` for 2.9):
`nvk-macos`, `nvk-fixes-after-def16`, `nvk-620-kernel`, `nvk-recycle`, `nvk-slab`, `nvk-slabdef`, `nvk-hubfix`,
`nvk-perf-boost-burst`, `nvk-rated-tdp`, `nvk-gps-maxpower`, `nvk-metal-wsi`, `nvk-card-select`, **`hwrt/ttu-nak`**,
**`hwrt/ttu-rq`**, then the two shared headers are copied in and `nvk/dlss/patch_dlss_cache.py` runs.

## Structure of an acceleration structure with the hardware part

```
AS base +0                 software BVH (nvk_bvh.h); header word hw_offset points at the appendix, 0 = none
AS base +hw_offset         struct nvk_hwrt_appendix (32 B): magic, generation, sizes, table offset, has_procedural
appendix +256              the hardware structure (header 0x380 B, then 128-byte nodes, then leaves)
appendix +table_offset     struct nvk_hwrt_geometry[geometry_count]  (bottom level)
```

`bvh/encode_ttu.comp` runs after `encode.comp` from the same intermediate BVH. Mode 2 clears the appendix, mode 0 writes
it, mode 1 rewrites the structure's own address after a copy or deserialize.

## Layout table

Status is **MEASURED** (read from structures the vendor driver built on the card, recorded in our own dumps, and judged by
`hwrt_layout_check.py` row by row) or **PROVISIONAL** (our own rule in layout generation 1: the encoder writes something
self-consistent and the walk in `hwrt_ref.c` agrees with it, but P0 missed on the RTX 5070). The layout checker covers the original header rows. The P0 and strip comparisons below cover the generation-2 records. Its instance encoder requires a generation-2 BLAS.

| id | field | status | evidence or procedure |
|---|---|---|---|
| R01 | word 0 of a bottom level is `0x00100003` | MEASURED | 8 recorded builds |
| R02 | word 1 is 7 in the original prefer-fast-trace captures | MEASURED | 8 recorded builds. The Windows 621.47 capture has 8. |
| R03 | word 2 is the total size | MEASURED | 8 recorded builds |
| R04 | u64 at 0x20 is the root offset, 0x380 in every build | MEASURED | 8 recorded builds |
| R05 | u64 at 0x40 is all ones | MEASURED | 8 recorded builds |
| R06 | u32 at 0x48 is 0x180 | MEASURED | 8 recorded builds |
| R07 | u32 at 0x58 is the reachable box count | MEASURED | The original single-box captures have 1. The Windows RTX 5070 and RTX 4050 hierarchy captures match the count reached by the box walk. |
| R08 | u32 at 0x60 is the primitive count | MEASURED | 8 recorded builds (1, 2, 4, 8, 16, 32, 64) |
| R09 | u64 at 0xd0 is the structure's own address | MEASURED | 8 recorded builds |
| R10 | size law: 1..8 prims 2560 B, 16 prims 3584, 32 prims 3712, 64 prims 5632 | MEASURED | 8 recorded builds |
| R11 | u32 at 0x10: geometry section offset 0x400, then 0x800, 0x880, 0xa00 | MEASURED | 8 recorded builds |
| R12 | vertex 0 verbatim at the section start | MEASURED | the three v0 pokes |
| R13 | box maximum at section +0x90 | MEASURED | the v0x and v1x pokes |
| R20 | packed vertex coordinates, shift and widths at leaf +0x7c | MEASURED for one and two triangles | All 11 distinct single-triangle leaf records and the two-triangle strip leaf match the Windows reference byte for byte. |
| R21 | packed child records in a 128-byte root | MEASURED for the captured strips | The two-triangle BLAS root matches Windows byte for byte. Larger Windows roots group multiple triangles under one child. NVK’s child ranges are verified by hits on every primitive and misses in every gap. |
| R22 | quantisation frame 0x180..0x37f | UNMEASURED | P2 |
| R23 | top-level instance record | PARTIAL | One active instance uses a tagged BLAS root address and the world-to-object transform. P3 covers multiple instances and other flags. |
| R24 | ray flags in the request other than the mask | UNMEASURED | P4 (not needed: the lowering classifies in the shader) |
| R25 | candidate reporting for non-opaque triangles and boxes | UNMEASURED | P4 (not needed: see above) |
| R26 | a query that starts at a bottom-level root | UNMEASURED | P4 (not needed) |
| R27 | tmin and tmax inclusive or exclusive | UNMEASURED | P5. The lowering never asks with tmin == a returned distance; the model assumes inclusive, the first ask uses the ray's own tmin |
| R28 | facing bit under a mirrored instance transform | UNMEASURED | P6 |
| R29 | whether the hardware reads the self address at 0xd0 | UNMEASURED | P7 |

Generation 1 writes, for the rows it has no measurement for: 2-child nodes of 128 bytes in the layout of
`nvk_hwrt_layout.h`, triangle leaves of 64 bytes holding the nine floats verbatim, and a top level of 128-byte instance
leaves. Row R04 is honoured (the root sits at 0x380 and is node 0), R03/R08/R11 are written, and all header words listed as
MEASURED are written with their measured values.

### 8-wide node option

`nvk/hwrt/hwrt_wide.c` is the 8-wide variant as a host reference: the binary tree is collapsed to up to eight children per 128-byte
node with 8-bit bounds in the node's own frame, rounded outward in the arithmetic the walk uses. The walk over it equals the model
bit for bit (0 of 9000 rays differ), it uses under two fifths of the binary tree's nodes, and boxes that do not contain their children
are caught. It models the shape rows R21/R22 suggest and is unmeasured like them. `NVK_HWRT_WIDE=1` (with `NVK_HWRT_QUERY=1`) selects it in the driver: `bvh/encode_wide.comp` runs after the 2-wide encode and overwrites the
node area in place (same bytes reserved, sparse slots, leaves and header untouched). Three kinds of pass: the depth word of every
intermediate box is cleared (the root gets 0), 64 propagation rounds give each box its parent's depth plus one (the traversal stack is 64
deep, so no tree here is deeper), and a box whose depth is a multiple of three becomes a wide node holding the descendants three levels
down (or the leaves met sooner), depth first. The passes are one text, `encode_wide_body.h`, compiled as GLSL for the driver and as C++ for
`hwrt_wide_shader.cpp`, which the host test runs on 40 random trees including 1 to 3 triangle ones: the node area it writes equals the
reference's byte for byte. The GPU's division may differ from the host's in the last bit, which can move a quantised bound by one step;
the outward widening keeps every box containing its child either way. P3 builds either shape on the card.

## Query region (what `check_ttu_region.py` judges)

Fifteen instructions, SM120, in this order. Offsets are in the 40..55 bit field of the low word; registers are aligned
64-bit pairs.

| # | opcode | fields |
|---|---|---|
| 0 | `0x3d0` open | bit 72 = 1 (fresh traversal) |
| 1 | `0x9d4` | length field = 12 |
| 2..6 | `0x3d1` store | offsets 0, 64, 80, 128, 512; source pair at 64..71, second pair (first + 2) at 32..39 |
| 7 | `0x3d3` go | |
| 8..13 | `0x3d2` load | offsets 896, 960, 976, 800, 784, 768; destination pair at 16..23, second pair (first + 2) at 64..71; type field 81..83 = 7; scoreboard i written (bits 110..112); bit 74 set on the last load only |
| 14 | `0x918` drain | waits on all six scoreboards |

## Measurement procedure (on a card)

Everything below uses our own driver and our own data. Nothing is read from, decompiled from, or compared with a vendor
binary. Run every GPU step through the bounded runner (own log directory, fault and WindowServer watch) and reboot after any
fault, as for every other GPU run. Only the process that sets `NVK_HWRT_QUERY` is affected; WindowServer never sees it.

**The probe.** `nvk/hwrt/probe/hwrt_probe.c` with `hwrt_probe.comp` builds a bottom and top level structure through the
driver under test, queries 256 rays under four flag sets (opaque, cull back, cull front, non-opaque with every candidate
confirmed) and compares each ray with a CPU reference; `--dump <dir>` writes `blas_<case>.bin` for `hwrt_layout_check.py`.
Use case `p0` for the first check. It sends one opaque ray through the interior of one triangle.
Case `p0-miss` moves the ray outside that same triangle. Case `strip-nNN` (1–64 triangles) requires
generation-2 BLAS and TLAS records with zero fallback flags. It traces an opaque ray through the
interior of each triangle and through each intervening gap, checking all four output words. The first ray has
origin (0.25, 0.25, 5) and direction (0, 0, −5). Case `pair` is equivalent to `strip-n02`.
Cases `A`, `nNN` (NN triangles in a strip) and `big` run the full grid. Compile against the Vulkan headers and build the shader with glslang.
`glslangValidator -V --target-env vulkan1.2 hwrt_probe.comp -o hwrt_probe.spv`, then
`NVK_HWRT_QUERY=1 ./hwrt_probe <loader dylib> hwrt_probe.spv p0`.

**P0 safety ladder.** Run one active lane and one opaque ray with `NVK_HWRT_QUERY=1` on a single triangle
built by `encode_ttu.comp` (`hwrt_probe ... p0`). A completed dispatch checks channel liveness. The probe
passes when the ray hits primitive 0 front-facing at `t = 1`. A miss fails the comparison. On a fault,
stop the session and record the GPU fault address and device result before interpreting the geometry.

A separate macOS replay using relocated Windows reference structures ended in `VK_ERROR_DEVICE_LOST`
with `FAULT_PDE` before the ray result was available. The page matched the address the previous lowering
would read for a zero hardware instance number. The raw instance number was unavailable after the fault.

With the patched renderer at `4c1396bc`, two monitored P0 runs on the same RTX 5070 and macOS 15.7.7 boot
used the same shader, opaque ray and GPU buffer addresses. The CPU expected a front-facing hit on primitive 0
of instance 0 at `t = 1`.

| Acceleration structures used for the query | GPU result words | Comparison |
| --- | --- | --- |
| Relocated Windows-built BLAS and TLAS | `3f800000 00000000 00000000 00000101` | Exact hit, exit 0 |
| NVK generation-1 BLAS and TLAS | `ffffffff 00000000 00000000 00000000` | Miss, exit 1 |

For the mixed controls, both hardware images were placed at the same aligned addresses as the passing replay,
and the instance reference was relocated to the selected BLAS. The Windows BLAS with the generation-1 NVK
TLAS missed. The Windows TLAS with the generation-1 NVK BLAS also missed. Each level independently
prevented the expected hit when paired with the known-good counterpart.

Generation 2 writes a child descriptor and quantized bounds for each triangle or range of triangles into a 128-byte root node.
The 128-byte triangle leaf stores the first vertex verbatim and packs the remaining vertices by axis,
with three widths and a shared shift. For two triangles it also stores the vertex selection and triangle count.
The instance record stores a tagged address of the BLAS root and three world-to-object rows. These values come from the current build's geometry,
transform and device addresses.

At `a829592d`, with both generation-2 structures built by NVK, P0 returned `3f800000 00000000 00000000 00000101`.
The off-triangle control returned `ffffffff 00000000 00000000 00000000`. Both probes exited 0.
No GPU fault or WindowServer restart was observed. All 23 synthetic queries matched the Windows 621.47
capture in all four words. Six multi-triangle cases and the masked-out instance used the software path.
The other 16 used generation-2 hardware traversal.

At `5679ef7e`, the `pair` probe on the same RTX 5070 reported generation 2 and zero fallback
flags for both NVK-built structures. Both the 128-byte BLAS root and the 128-byte triangle leaf matched
the corresponding Windows 621.47 records byte for byte.

| Ray at (x, 0.25, 5), direction (0, 0, −5) | macOS GPU result words | Comparison |
| --- | --- | --- |
| x = 0.25 | `3f800000 00000000 00000000 00000101` | Windows `n02` matched in all four words. Primitive 0, instance 0, front-facing at exactly `t = 1`. |
| x = 2.25 | `3f800000 00000001 00000000 00000101` | CPU reference matched. Primitive 1, instance 0, front-facing at exactly `t = 1`. |
| x = 1.50 | `ffffffff 00000000 00000000 00000000` | CPU reference matched. Gap between triangles. |

The Windows capture contains the first ray for this geometry. Replaying all 23 captured queries matched
all four result words in every case. Seventeen used the RT cores. The five larger strips and the zero-mask
instance used software traversal.

On macOS, the `n02` grid matched the CPU in all 1,024 comparisons across four ray-flag settings. Three more
two-triangle grids with a shared edge, overlap at different depths, and oblique geometry also matched
(3,072 comparisons). The monitors recorded no GPU fault, device loss or WindowServer restart. Running
`pair` against the single-triangle encoder failed before dispatch on its generation-0 BLAS.

### RTX 5070 triangle strips through 64 primitives

One workgroup builds a BLAS from the current geometry. Each participating lane packs one or two consecutive
primitives into a 128-byte leaf with its first primitive ID. Up to 12 children in the root address consecutive
ranges of these leaves. Each child stores the union of its triangles’ bounds, the number of leaf blocks to
advance, and the starting triangle within the next block. A block that fails validation leaves the whole
structure on the software path. The triangle and instance addresses come from the NVK build.

| Windows case | Triangles | macOS result for the captured ray | Mac probes through triangles / gaps |
| --- | ---: | --- | ---: |
| `n04` | 4 | Primitive 0 at `t = 1` | 4 hits / 3 misses |
| `n08` | 8 | Primitive 0 at `t = 1` | 8 hits / 7 misses |
| `n16` | 16 | Primitive 0 at `t = 1` | 16 hits / 15 misses |
| `n32` | 32 | Primitive 0 at `t = 1` | 32 hits / 31 misses |
| `n64` | 64 | Primitive 0 at `t = 1` | 64 hits / 63 misses |

In each case both NVK-built structures selected generation 2 with zero fallback flags. The captured ray
returned `3f800000 00000000 00000000 00000101`, an exact four-word match to native Windows 621.47 on the
same card. Windows recorded one ray per strip. The additional per-primitive and gap rays on macOS matched
the CPU reference. The five grids also passed all 5,120 comparisons across four ray-flag settings. The
monitors recorded no GPU fault, device loss or WindowServer restart. For `n64`, NVK used 32 two-triangle
leaves grouped under eight children. Windows used 13 leaves.

All 23 captured queries matched Windows in all four words. Twenty-two used hardware traversal. The
zero-mask instance used software and missed as expected. A separate 65-triangle BLAS and an eight-triangle
BLAS with one inactive primitive both selected software and preserved the expected hit on primitive 0.

### RTX 5070 single-root layouts through 96 primitives

The flat root uses up to 12 child slots and up to eight triangles per child. A build
with one triangle geometry can now use this encoding through 96 primitives. The same
eligibility checks apply to inactive primitives and unsupported instance layouts.

On the RTX 5070 with macOS 15.7.7, all 23 cases from the Windows NVIDIA 621.47 capture
through 64 triangles matched all four result words. With software triangle hits disabled
in a test renderer, each size from 65 to 96 passed the strip probe under four ray flag
sets, with 20,480 hit and miss checks. The standalone Vulkan and D3D12 inline-query
benchmark also passed at 65, 72, 95 and 96 triangles. The 97- and 1,024-triangle
controls retained software traversal. The monitors recorded no GPU fault or WindowServer
restart during those runs.

### Windows hierarchy references

On the RTX 5070 with NVIDIA 621.47, the hierarchy capture passed 20,011 Vulkan ray
queries and the smaller scene capture passed 2,082. The 19 overlapping layouts matched
between captures. All hierarchy ray rows matched the RTX 4050 Laptop GPU on NVIDIA
581.86 and the NVK software baseline. The original ray hit primitive 0 at exactly
`t = 1`.

Run `python3 nvk/hwrt/hwrt_hierarchy_check.py <capture.zip>` to walk the 128-byte
boxes from the recorded root. An active child record with a zero descriptor links
to another box. Add the node-relative offset at `0x1c` to the current box index to
find the first box child, then advance one box for each successive box child. The
check verifies the visited count against `0x58` and checks each child's origin
against the parent slot's quantized bounds.

| RTX 5070 Windows layout | Structure | Boxes | Levels |
| --- | --- | ---: | ---: |
| 96-triangle strip | BLAS | 3 | 2 |
| 1,024-triangle strip | BLAS | 27 | 3 |
| 4,096-triangle strip | BLAS | 125 | 3 |
| 4,096 triangles in two clusters | BLAS | 157 | 3 |
| 1,024 instances | TLAS | 205 | 4 |

### RTX 5070 hierarchy encoder

NVK builds larger triangle structures and multi-instance structures in 128-byte
boxes with up to 12 children. A leaf box groups up to 96 triangles or 12 instances.
Larger builds add as many box levels as the build requires within the device's
advertised acceleration-structure limits. Each level uses the exact bounds saved
by the previous level. Box links and parent links are relative to the current box.
Builds with inactive entries or unsupported geometry fall back to software.
Shaders that read uncommitted candidate geometry also use software traversal,
which preserves candidate state when a shader rejects a hit.

The hardware result for a hierarchical TLAS returns its one-based instance ID in
word 4. Hierarchical BLAS leaves report a flat input index. NVK uses that index to
recover the original primitive and geometry IDs and the per-geometry flags from
the software BVH's triangle record. This also preserves separate geometry IDs
when adjacent input triangles share a hardware leaf block.

On the RTX 5070 with macOS 15.7.7, all 20,011 Windows ray rows matched the NVK
replay. With software triangle hits disabled in a diagnostic renderer, 20,009 of
those rows passed using the RT cores, including the 4,096-triangle clustered
layouts and the 1,024-instance layout. The two masked-overlap rays passed with
software traversal. The strict Vulkan benchmark passed through 16,384 triangles,
and the standalone Proton D3D12 inline query passed at 1,024, 4,096 and 16,384
triangles. The monitored dispatches completed without device loss, GPU recovery,
or a WindowServer restart.

The repository's Vulkan strip probe checks every triangle and the gap between
each pair under four ray flag settings. Run `strip-n96` and `strip-n97` with
`NVK_HWRT_QUERY=1` to check both sides of the flat-to-hierarchical transition,
and `strip-n16384` to check a multi-level BLAS. The probe requires the
expected hardware layouts and compares the hit and miss result words.

**P1 fit the measured rows.** Capture bottom-level structures for the cases `A`, `B`, `n02` .. `n64` and the nine `poke_*`
cases (definitions in the header of `hwrt_layout_check.py`) with the vendor driver on the Linux boot, copy the dumps into
one directory and run `python3 nvk/hwrt/hwrt_layout_check.py <dir>`. Every row R01..R13 must PASS; the rows already pass on
the dumps recorded earlier.

**P2 pin the node and leaf rows (R20..R22).** For each unpinned field, change the generation-1 rule for that field only,
rebuild, and run the P4 ray set against our structure. The card is the oracle: a field is pinned when 32 of 32 rays agree
with the CPU reference for the whole scene set (one triangle, 8, 16, 64 on a strip, clustered, one triangle 100 times
larger). Bisect with the dumps from P1: the bytes our encoder writes and the bytes the vendor driver wrote for the same
scene differ in a short list of offsets; change them one at a time. Record each pinned field in the table above and in
`nvk_hwrt_layout.h`, and bump `NVK_HWRT_LAYOUT_PROVISIONAL` to the next generation.

**P3 top level (R23, R07).** Build a top level with 1, 2 and 16 instances, varied masks, a two-geometry bottom level, and
repeat P1/P2 for the instance record, the transform (3x4, row order), and the mask and flag bytes.

**P4 ray set.** The 32-ray corpus in `data/ray_cases_fresh.json` plus 1000 random rays per scene, queried through the
`hwrt_probe` (`NVK_HWRT_QUERY=1`) and through `NVK_HWRT_QUERY` unset on the same structure build. Pass: distances equal to
within 1 ulp, same instance, geometry and primitive, same facing; software and hardware agree on every ray that is not a
bit-identical tie. The ray flags and non-opaque cases of `hwrt_model_test.c` are the cases to add to the probe next.

**P5 tmin and tmax.** One triangle at a known distance; ask with tmin equal to, one step below and one step above that
distance, and with tmax likewise. Record the four answers in R27. If tmin is exclusive the lowering's one-step advance is
redundant but harmless; if tmax is exclusive nothing changes either, because the lowering asks with the committed distance.

**P6 mirrored transform.** The same triangle under +1 and -1 scale; the facing bit answers R28, and the lowering's XOR with
the instance flip flag is then either right as written or needs the transform determinant.

**P7 self address.** Copy a bottom level to a new address with and without the mode-1 rewrite; answers R29. If the hardware
never reads the word the relocation pass can go.

**P8 Cyberpunk.** Only after P0..P7: `NVMTL_HWRT=1`, one run of the benchmark, compare to the recorded software-traversal
number for the same settings with RT on. Flip the default only on that evidence.

## Checks that run without a card

```
bash nvk/hwrt/run_host_tests.sh                         # model, encode mapping, ABI, region judge, layout judge
bash nvk/hwrt/run_cpu_checks.sh <patched Mesa tree> build   # machine code of the query region and of the lowering (needs a built NVK tree)
cc -Iplugin -o /tmp/tap tools/test_app_profile.c && /tmp/tap   # the profile opt-in
```
