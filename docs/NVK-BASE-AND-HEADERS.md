# NVK base revision and NVRM header provenance

## Mesa base

`nvk/MESA_BASE` pins official Mesa **26.3.2** at
`959338a325b2ef29977b68cd67fd34df39a97093`. The default `3.0` profile uses the
capability-negotiated mapping ABI with NVIDIA 620.70.06 and retains the fork's
BAR-aware memory layout and GPU-copy frontends. Native Zink uses the same Mesa
revision with its own source check and Gallium overlay. The two components
communicate through Vulkan. [Zink build instructions](ZINK-OPENGL.md#build-commands)

Mesa 26.3.2 fixes NAK image stores (SuStGa channel masks and 64-bit stores),
frees NVK's indirect-copy shader at device teardown, limits 64-bit float
atomics to Turing and newer, and carries NIL image-layout error handling,
Vulkan runtime buffer-alignment and memory-budget helpers, NIR fixes and a Zink
resolve fix. The release archive matches the `mesa-26.3.2` tag file for file.
All 48 patches of the default `3.1` NVK chain, the `3.0` and `2.8` chains and
the optional `nvk-upstream-nak` patch apply without fuzz after two rebases:
the `nvk-macos` device-teardown hunk follows the new `copy_indirect` free, and
the SuStGa hunks that 26.3.2 now contains left `nvk-upstream-nak-nov2026`.
The renderer keeps all 2,325 exports of the 26.3.1 build.
[Mesa 26.3.2 release notes](https://docs.mesa3d.org/relnotes/26.3.2.html)

On RTX 2060 SUPER with Tahoe 26.7.3, a complete local package built from the
26.3.2 base passed the bundle tests on the installed 3.4.1 kernel driver:
native Minecraft and the Wine frontend, 43 Zink OpenGL cases, and Windows
Vulkan, D3D11 through DXVK 3.2 and D3D12 through vkd3d in a fresh Wine 11.0
prefix, plus the package, provider and runtime checks. Installed-driver and
in-game testing on 26.3.2 and qualification on other hardware remain pending.

The native `mesa_clc` and `vtn_bindgen2` tools must come from the exact patched
Mesa source used for the renderer. The builder records their source inputs and
rejects stale or unidentified tools. Target dependencies must resolve to system
libraries/frameworks; MacPorts LLVM and SPIR-V packages are build dependencies.

The optional `nvk/nvk-upstream-nak.patch` requires reconciling an overlapping
SM120 latency hunk and revalidating the compiler before use with stable Mesa.
The earlier qualification records cover the 26.3.0 baseline.
[NVK 26.3.0 evaluation](MESA-26.3.0-UPDATE.md) · [Zink 26.3.0 evaluation](ZINK-MESA-26.3.0.md)

## NVRM headers

NVK is compiled against the 610.57.04 open kernel module headers with the NVOS change in `nvk/ogkm-nvos-620.patch`; the
kernel module is built from 620.70.06. `tools/nvk_header_abi.py` compares, between module versions, every struct and
constant in the 135 headers the NVRM backend preprocesses to, restricted to the 198 names the backend sources use.

| compared with 620.70.06 | structs differing | structs missing | defines differing | defines missing |
|---|---|---|---|---|
| 610.57.04 + NVOS change (shipped) | 0 | 0 | 0 | 0 |
| 615.78.08 (the headers 2.8 was built with) | 0 | 0 | 0 | 0 |

Control: the same tool without the restriction (`--all`) reports 13 structs differing, 7 missing, 20 constants differing and
126 missing between the shipped headers and 620.70.06, so the comparison does see changes when they exist; none of them
is a name the backend uses. The header list is produced by preprocessing the backend sources with `-MM` and keeping the
files that resolve into the module tree.
