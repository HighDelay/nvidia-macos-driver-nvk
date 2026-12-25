# Developing the driver

This is the guide for working on the driver's source. To report a bug, see `CONTRIBUTING.md`. For how the parts fit
together, read `docs/HOW-IT-WORKS.md` first.

## How changes get in

The fork maintainer reviews and merges changes. You work in your own fork and send a pull request
to `main`; nothing lands without review. A small pull request with a clear test is merged much faster than a big one.

1. Fork the repository and clone your fork with full history (`git clone` without `--depth`): the tests' negative
   controls read earlier revisions of the source and fail on a shallow clone.
2. Make one change on its own branch.
3. Run the applicable host tests (below) before opening the pull request.
4. Sign off every commit (`git commit -s`, see "Sign-off" below) and open the pull request with the template filled in.

## What you need

| Part | Folder | Needs |
|---|---|---|
| Metal plugin (`NVMTLDriver.bundle`) | `plugin/` | Xcode 16 |
| Shader translator (`libnvmtl_translate.dylib`) | `translator/` | Rust (stable) |
| Vulkan layer (NVK, as patches on Mesa) | `nvk/` | Meson, Ninja, Rust, Mesa at the commit in `nvk/MESA_BASE` |
| Kernel drivers (NVRM, NVRMFB, NVAccel, NVRMAGDC and the smaller ones) | `kexts/` | Xcode 16, NVIDIA's `open-gpu-kernel-modules` at tag `620.70.06` |
| Native OpenGL (Zink) | `zink/` | see `docs/ZINK-OPENGL.md` |
| DLSS support | `dlss/` | see `dlss/README.md` |
| Installer, uninstaller and what goes in the package | `package/` | a shell |
| Build scripts | `build/` | |
| Tests and developer tools | `tools/` | Python 3.12 or newer, the Xcode command line tools |
| Design notes | `docs/` | |

The host tests need only a Mac with Python and the Xcode command line tools. They need no NVIDIA card.

## Tests

```bash
python3 tools/run_all_tests.py -j 3 test_device_refusal.py test_stream_uncached.py test_webkit_fixup_efi.py
python3 tools/rotation/native_attributes_test.py
```

The runner accepts test filenames and prints failures with the end of their output.
The workflow in `.github/workflows/tests.yml` lists the modern integration checks
and retained fork regressions that run on pull requests. Add the relevant tests
when changing another component.

Running without filenames discovers all top-level tests, including historical
upstream fixtures for deferred kernel/power implementations and probes requiring
explicit runtime arguments. Those failures are not a qualification result for
this fork. See `docs/UPSTREAM-3.0-INTEGRATION.md` for the baseline comparison and
scope; never count an unavailable fixture or an excluded feature as a pass.

Each fix comes with a test in `tools/` that fails on the code before the fix (a negative control) and passes after it.
Read two existing ones before writing yours, for example `tools/test_stream_uncached.py` and
`tools/test_nvrmfb_connect_owed.py`.

## Measuring shadow-map rendering

Build the Metal probe and pass the path of the candidate NVMTLDriver binary. Keep the matching
translator and runtime beside it. Run both modes with the same dimensions and repeat in reverse order.

```bash
xcrun clang -O2 -fobjc-arc -framework Foundation -framework IOKit -framework Metal \
    tools/nvmtl_shadow_bench.m -o nvmtl_shadow_bench
NVMTL_PROCESS_ENV=1 NVMTL_DEPTH_COMPRESSION=0 ./nvmtl_shadow_bench "$DRIVER" 2560 1440
NVMTL_PROCESS_ENV=1 ./nvmtl_shadow_bench "$DRIVER" 2560 1440
```

For automatic selection, leave both colour and depth compression overrides unset in the environment
and driver configuration. The dimensions refer to each of four private D32 targets. A 3440×1440
receiver samples the maps with comparison filtering. Compare the dynamic GPU medians across runs.
The cached case excludes shadow generation. Each mode discards four warmup frames and measures 15
frames with a completion wait per frame. Compare the output hashes across runs. The probe also checks
alternating shadow updates against individually completed writes and reads. This measures rasterized
shadows. Use a separate ray-tracing workload to measure ray traversal.

## Measuring frame cadence

Use Xcode's Metal System Trace to measure a running game's presentation cadence. Find its PID in Activity
Monitor, load a repeatable scene, and let shader compilation and streaming settle. During the capture, keep
the game visible and in the foreground.

```bash
python3 tools/nvmtl_frame_perf.py record GAME_PID baseline.trace --seconds 20 > baseline.json
python3 tools/nvmtl_frame_perf.py summarize ORIGINAL_GAME_PID baseline.trace
```

`displayed_frames.cadence.rate_hz` measures displayed FPS for a game with one presenting swapchain.
`present_requests` measures the application's request cadence. If the trace supplies fewer than two
confirmed displays, the displayed cadence is null. Keep that run for diagnostics and repeat the capture
before comparing displayed FPS. Frame intervals are reported in milliseconds. The 1% low is the inverse
of the mean of the slowest 1% of intervals, rounded up to a whole number of intervals, and requires at
least 100 intervals.

Repeat a baseline and change one variable at a time. Record the driver revision, OS, GPU, scene,
output resolution, render scale, quality settings and frame cap. Compare displayed FPS and P95/P99
frame times across runs. Take `nvmtl-smi` samples during comparable runs to check clocks, board power
and utilization. Keep raw traces and captures outside Git.

## Building

`README.md` ("Build from source") lists the build commands in order, and `docs/HOW-IT-WORKS.md` explains what each
part is. `build/build_release_inputs.sh` builds everything a release package is made from; its header lists the tools
and source trees it expects and the environment variables that point at them.

Rebuild both accelerators whenever `nvrm_vram_abi.h` or `nvrm_gpuva_abi.h` changes: an accelerator built against an
older ABI loads, but the framebuffer driver refuses all its memory requests and the desktop stays black.

For a replacement AIR LLVM runtime, build with `build/build_air_runtime.sh`
using the pinned LLVM 21.1.8 source, matching CMake and third-party source
directories, zstd headers, and the packaged zstd library. Pass the build
output as `--air-runtime` to `build/stage_package.py`. Staging verifies the
LLVM C exports, weak binding records, signatures, and zstd identity before
sealing the Metal bundle. Run `tools/test_air_runtime.py` with `AIR_RUNTIME`
set to the rebuilt dylib to exercise both LLVM load orders.

### Release builds in CI

The [Release package](.github/workflows/release-package.yml) workflow builds the release set by
[`build/ci/release.env`](build/ci/release.env). It only runs when it is started by hand: Actions → Release package →
Run workflow, then choose the branch. From a terminal:

```sh
gh workflow run release-package.yml --ref release/<version>
```

1. Five jobs build the kexts, NVK, Zink, the Metal plugin with its translator, and the optional components.
2. `build/prepare_release_base.py` takes the previous public release, checks its digest, and sets the new version and
   renderer. `build/stage_package.py` and `build/package_zink.py` then add the new binaries. Files whose sources did not
   change are kept from the previous release, and `build/ci/verify_package.py` checks that they are identical.
3. The kexts are linked into an isolated auxiliary collection on macOS 15 and 26.

The run keeps the archives with `SHA256SUMS` as `release-assets` and the logs and identities as `build-records`. It does
not create a release: download the assets, check them and attach those exact files to a draft. The runners have no NVIDIA
GPU, so a passing run says nothing about booting, displays or rendering.

After the draft is reviewed and its commit is merged into `main`, push the tag and start
[Publish release](.github/workflows/publish-release.yml) with `preview` or `latest`. The tag comes first because GitHub
does not let a workflow tag a commit whose workflow files differ from `main`. The workflow checks the draft's
archives against `SHA256SUMS`, publishes the same files and notes from the GitHub Actions account and removes the draft:

```sh
git tag -a v<version>-nvk -m "v<version>-nvk" <commit of the draft> && git push origin v<version>-nvk
gh workflow run publish-release.yml -f tag=v<version>-nvk -f channel=preview
```

For the next release, change `release.env`: the new version, the previous version and the digests of its driver and ARM
scripts archives. The signed ARM runtime is taken from that ARM archive and checked against `tools/arm-apps/source.json`.
If the source of an inherited file changed, add its build to `build/ci/` first.

`NULLMOTH_BUILD_HOST=local` makes the plugin, translator and codec build scripts run on the current Mac without SSH.

## Testing on real hardware

- A bad kernel driver stops the Mac from starting. Before you install a build of your own, make sure you can get
  back: keep the package's `uninstall.sh` and the backup folder the installer names, and know how to start with the
  driver off (`README.md`, "Uninstall").
- Change one component at a time (the plugin, the Vulkan layer, or the kernel drivers), restart, and check that the
  desktop comes up before you change the next.
- Never test on a machine whose data you cannot lose.
- State kernel compilation, isolated kernel-collection checks and actual boot tests separately. Record the GPU,
  macOS version and observed results; a source merge or link check does not qualify a new boot.
- A fix is proven on the application or display that showed the problem, not only on a small test program.

### Testing ray-query threadgroups

Use an isolated plugin build and launch the test process with `NVMTL_PROCESS_ENV=1` and
`NVMTL_RAY_TILES=1`. This experimental option splits eligible 16×16×1 compute groups into
8×16×1 groups while keeping the same grid. It requires grid position, a read-only indirect
instance acceleration structure and a null intersection table. Group-dependent inputs and
unrecognized argument layouts keep the original shape. Leave `NVMTL_TG_RESHAPE` unset.

Compare against a fresh launch with `NVMTL_RAY_TILES=0` using the same camera sequence and
render settings. Verify group sizes with `NVMTL_DISPATCH_TIME=1` and compare rendered frames
before timing runs with diagnostics off. Run `python3 tools/test_air_analysis_cache.py` for
metadata and dispatch checks.

### Driver-pinned Shared buffers

Roblox (`RobloxPlayer`) puts each Shared buffer of 4 MB or more in pages the driver maps and pins
itself. Any Shared buffer of 1 MB or more also falls back to them when system memory is refused.
This keeps its texture staging out of the kernel's system-memory limit. Other processes are unchanged.

- Pinned pages are locked in RAM, so their total is capped at an eighth of RAM.
- Nothing is pinned while macOS reports memory pressure. A refused buffer fails as before.
- `NVMTL_SHARED_HOSTPIN_FIRST_KB` and `NVMTL_SHARED_HOSTPIN_MIN_KB` set the two thresholds for any process,
  and `0` turns them off.
- `NVMTL_SHARED_HOSTPIN_BUDGET_MB` sets the cap, up to half of RAM.
- Run `python3 tools/test_shared_hostpin.py` for the limits and the page lifetime.

## Rules for changes

- No Apple code. Nothing written by Apple goes into this repository: no binaries, no files copied from macOS, and
  nothing generated from private headers.
- No NVIDIA code that NVIDIA has not published as open source. The kernel side builds on NVIDIA's
  `open-gpu-kernel-modules`; GPU firmware is downloaded on the user's machine under NVIDIA's redistribution licence and
  is not stored here.
- Other people's code keeps its licence. If you add or update third-party code, say where it comes from, pin the
  exact version, and add its licence text to `licenses/` and a line to `NOTICE`.
- General fixes only. A change fixes the Metal, Vulkan or display behaviour that is wrong, for every card the code
  supports. A special case for one application or one machine is not accepted.
- Find the cause first. Say in the pull request what you measured and how it shows the cause. A change that makes a
  symptom go away without a known cause is not accepted.
- A machine that works today must still work. A behaviour change sits behind the condition that identifies the
  broken case.
- No secrets, keys or personal data in code, tests or logs.
- Fail loud. If a step cannot do what it says, it stops and says why.
- Keep comments plain: explain why the code does what it does.

## Sign-off

Every commit must be signed off: `git commit -s` adds a `Signed-off-by:` line with your name and email. It certifies
that you wrote the change, or have the right to submit it, under this repository's licence, as set out in the
Developer Certificate of Origin (<https://developercertificate.org>). Pull requests with unsigned commits cannot be
merged.

## Where to start

Issues labelled `help wanted` are open for anyone, and `CONTRIBUTING.md` lists the areas with the most open problems.
If you own a card or laptop named in an open issue, the most useful thing is often the measurement the issue asks
for. Ask in the issue before starting something large, so two people do not build the same thing.
