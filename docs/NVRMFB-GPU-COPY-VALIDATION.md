# NVRMFB GPU scanout-copy validation

The GPU scanout copy is off on every device in the generic build, with or
without `nvrmfbcopyflip=1`: that boot-arg selects the buffered CPU copy.
`NVRM_COPY_GPU_DEFAULT=0` is the default and keeps the provider unadvertised.
Building with `NVRM_COPY_GPU_DEFAULT=1` advertises it on any device, and then
only a boot with `nvrmfbcopyflip=1` uses it. The runtime switch can disable copy
only after the provider is advertised. Pitch, allocation and fault checks
still apply. To enable the provider in a test build, run

```sh
OGKM=/path/to/open-gpu-kernel-modules-620.70.06 \
MINVER=15.0 \
FB_DEFS=-DNVRM_COPY_GPU_DEFAULT=1 \
bash build/fb_build.sh kexts out/nvrmfb-gpu-copy
```

The release-input builder forwards an optional `NM_FB_DEFS` value to that
same build as `FB_DEFS` and records it in `BUILD.txt`. Set `STEPS=fb` to rebuild
only this component in an otherwise configured release environment:

```sh
NM_FB_DEFS=-DNVRM_COPY_GPU_DEFAULT=1 \
STEPS=fb \
bash build/build_release_inputs.sh /path/to/release-inputs
```

With no `NM_FB_DEFS`, the release-input builder builds the generic default,
which has no GPU copy.
Keep the package's existing NVRMFB `Info.plist` and signing policy when
replacing only its executable.

After installing and booting the candidate, inspect the IOService properties
for both framebuffer instances:

```sh
ioreg -p IOService -l -w0 | rg -n -B 12 -A 3 'NVRMBufferedCopyPresentVRAM'
```

Each relevant display framebuffer should show
`"NVRMBufferedCopyPresentVRAM" = Yes`. This is the provider property read by
NVAccel while it registers the GPU VRAM-copy call. The separate
`NVRMBufferedCopyPresent` property selects the CPU-mapped path.

Then verify that the GPU-copy route is enabled and both heads are receiving
copies while the compositor is presenting:

```sh
sysctl debug.nvrmfb_copy_present_gpu \
  debug.nvrmfb_copy_present_gpu_h0 \
  debug.nvrmfb_copy_present_gpu_h1 \
  debug.nvrmfb_copy_present_gpu_completed
```

The route switch should read `1`, and both per-head counters should increase
during live presentation. A route switch of `1` with counters that remain
zero does not establish that the GPU path ran. Check the framebuffer provider
property, loaded NVRMFB UUID, matching display heads, and copy counter deltas
before interpreting frame-trace coverage.

For each framebuffer, `NVRMLastModeLinkBpc` in IORegistry records the NVKMS
link depth at the last successful mode commit. An absent value is unknown.
Compare this with the scanout format separately. A 10-bit source or desktop
does not establish the physical link depth.
