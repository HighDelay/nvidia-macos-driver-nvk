#!/bin/bash
set -euo pipefail
. "$(dirname "$0")/common.sh"
TOOLS=$WORK/tools
link_tools "$TOOLS" python3 meson ninja bison flex pkg-config llvm-config llvm-spirv glslangValidator \
  spirv-as spirv-val
use_rust
system_zlib_pkgconfig "$WORK/sysroot/lib/pkgconfig"
export WORK ROOT
export -f fetch_commit die fetch_mesa fetch_nvidia_610 fetch_vulkan_headers
run_parallel "$WORK/logs" \
  'mesa=fetch_mesa "$WORK/mesa"; echo fetched' \
  'nvidia-610=fetch_nvidia_610 "$WORK/nvidia-610"; echo fetched' \
  'vulkan-headers=fetch_vulkan_headers "$WORK/vulkan-headers"; echo fetched' \
  'cbindgen=cargo install cbindgen --version 0.29.4 --locked --root "$WORK/cbindgen"; "$WORK/cbindgen/bin/cbindgen" --version' \
  'bindgen=cargo install bindgen-cli --version 0.73.2 --locked --root "$WORK/bindgen"; "$WORK/bindgen/bin/bindgen" --version'
SDKROOT=$(xcrun --show-sdk-path)
export SDKROOT
export NVK_PATH=$TOOLS:$WORK/cbindgen/bin:$WORK/bindgen/bin NVK_SYSROOT=$WORK/sysroot NVK_JOBS=$JOBS LIBCLANG_PATH=$CONDA_PREFIX/lib
export PKG_CONFIG_PATH=$WORK/sysroot/lib/pkgconfig:$CONDA_PREFIX/lib/pkgconfig:$CONDA_PREFIX/share/pkgconfig
BUILD=$WORK/nvk
if ! bash "$ROOT/build/build_nvk.sh" "$WORK/mesa" "$WORK/nvidia-610" "$BUILD" 3.1; then
  for log in clc-native.setup.log clc-native.log setup.log build.log; do
    [ ! -f "$BUILD/$log" ] || { echo "== $log"; grep -nE 'ERROR|FAILED|error:' "$BUILD/$log" | tail -40 || true; tail -60 "$BUILD/$log"; }
  done
  exit 1
fi
RENDERER=$OUT/nvk/libvulkan_nouveau.dylib
mkdir -p "$OUT/nvk"
cp "$BUILD/libvulkan_nouveau.dylib" "$RENDERER"
codesign --force --sign - --timestamp=none "$RENDERER"
codesign --verify --strict "$RENDERER"
cp "$BUILD/BUILD.txt" "$BUILD/source-inputs.txt" "$BUILD/exports.txt" "$OUT/nvk/"
export BUILD
run_parallel "$WORK/tests" \
  'queue-finish=python3 "$ROOT/tools/test_nvk_queue_finish.py" "$BUILD/mesa"' \
  'small-bar=python3 "$ROOT/tools/test_nvk_small_bar_memory.py" --mesa "$BUILD/mesa" --headers "$WORK/vulkan-headers/include" --output "$WORK/small-bar"'
pack nvk
