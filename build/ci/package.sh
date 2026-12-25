#!/bin/bash
set -euo pipefail
. "$(dirname "$0")/common.sh"
IN=$WORK/in
ASSETS=$WORK/assets
RECORDS=$WORK/records
NAME=nvidia-macos-driver-$RELEASE_VERSION-nvk
for part in kernel nvk zink userland optional; do
  mkdir -p "$IN/$part"
  tar -C "$IN/$part" -xf "$WORK/artifact/$part.tar"
done
mkdir -p "$ASSETS" "$RECORDS" "$WORK/base"
export ROOT WORK IN BASE_VERSION BASE_SHA256
export -f fetch_commit fetch_file die fetch_nvidia_620 fetch_vulkan_headers
run_parallel "$WORK/logs" \
  'nvidia-620=fetch_nvidia_620 "$WORK/nvidia-620"; echo fetched' \
  'vulkan-headers=fetch_vulkan_headers "$WORK/vulkan-headers"; echo fetched' \
  'base=fetch_file "https://github.com/HighDelay/nvidia-macos-driver-nvk/releases/download/v$BASE_VERSION-nvk/nvidia-macos-driver-$BASE_VERSION-nvk.tar.gz" "$WORK/base.tar.gz" "$BASE_SHA256"; tar -C "$WORK/base" -xzf "$WORK/base.tar.gz"; echo extracted'
BASE=$WORK/base/pkgroot
RENDERER=$IN/nvk/nvk/libvulkan_nouveau.dylib
HEADERS=$WORK/vulkan-headers/include
ZINK=$IN/zink/zink
codesign --verify --strict "$RENDERER"

python3 "$ROOT/build/build_zink_vulkan.py" "$ZINK" --renderer "$RENDERER" --headers "$HEADERS"
VULKAN_HEADERS=$HEADERS bash "$ROOT/build/build_cgl_zink.sh" "$ZINK" "$WORK/cgl"
bash "$ROOT/build/build_gld_bridge.sh" "$ZINK" "$WORK/gld"
python3 "$ROOT/build/ci/compare_dispatch.py" "$BASE/Library/GPUBundles/nvmtl/zink/cgl-dispatch-map.json" "$ZINK/cgl-dispatch-map.json"

python3 "$ROOT/nvk/native-macos/build.py" --output "$WORK/minecraft" --renderer "$RENDERER" --headers "$HEADERS"
python3 "$ROOT/nvk/wine-macos/build.py" --output "$WORK/wine-frontend" \
  --renderer "$WORK/minecraft/lib/libnvk_renderer.dylib" --headers "$HEADERS"
python3 "$ROOT/nvk/wine-macos/provider.py" --base "$BASE/Library/GPUBundles/nvmtl/wine" \
  --frontend "$WORK/wine-frontend" --renderer-source "$RENDERER" --output "$WORK/wine-provider"

python3 "$ROOT/build/prepare_release_base.py" "$BASE" "$WORK/prepared/pkgroot" \
  --version "$RELEASE_VERSION" --renderer "$RENDERER" | tee "$RECORDS/release-base.json"
python3 "$ROOT/build/stage_package.py" "$WORK/prepared/pkgroot" "$WORK/staged/pkgroot" \
  --plugin "$IN/userland/plugin/NVMTLDriver" --translator "$IN/userland/translator/libnvmtl_translate.dylib" \
  --nvrm "$IN/kernel/nvrm/NVRM.kext" --framebuffer "$IN/kernel/fb/NVRMFB.kext" --agdc "$IN/kernel/agdc/NVRMAGDC.kext" \
  --accel-15 "$IN/kernel/accel/15/NVAccel.kext" --accel-26 "$IN/kernel/accel/26/NVAccel.kext" \
  --minecraft-runtime "$WORK/minecraft" --wine-runtime "$WORK/wine-provider"
OGKM=$WORK/nvidia-620 python3 "$ROOT/build/package_zink.py" --base "$WORK/staged/pkgroot" --zink "$ZINK" \
  --stage "$WORK/final/pkgroot" --archive "$ASSETS/$NAME.tar.gz" --build-records "$RECORDS/package" \
  --webkit-fixup-build "$IN/optional/webkit" --audio-build "$IN/optional/audio" --native-gld
mv "$ASSETS/$NAME.tar.gz.sha256" "$RECORDS/"

PROVIDER=wine-nvk-provider-$RELEASE_VERSION-nvk-dxvk-3.2.tar.gz
ARM=nvidia-arm-scripts-$RELEASE_VERSION.tar.gz
python3 "$ROOT/build/ci/archive_provider.py" "$WORK/wine-provider" "$ASSETS/$PROVIDER"
cp "$IN/optional/arm/$ARM" "$ASSETS/$ARM"
(cd "$ASSETS" && shasum -a 256 "$NAME.tar.gz" "$PROVIDER" "$ARM" > SHA256SUMS && cat SHA256SUMS)

mkdir -p "$WORK/check"
tar -C "$WORK/check" -xzf "$ASSETS/$NAME.tar.gz"
export CHECK=$WORK/check/pkgroot BASE ASSETS PROVIDER RELEASE_VERSION RECORDS
run_parallel "$WORK/tests" \
  'package=python3 "$ROOT/build/ci/verify_package.py" "$CHECK" --base "$BASE" --version "$RELEASE_VERSION" --report "$RECORDS/verification.json"' \
  'runtime-check=bash "$CHECK/nullmoth-runtime-check.sh" "$CHECK" 15.5' \
  'provider-archive=mkdir "$WORK/provider-check"; tar -C "$WORK/provider-check" -xzf "$ASSETS/$PROVIDER"; diff -r "$WORK/provider-check/wine-provider" "$CHECK/Library/GPUBundles/nvmtl/wine"; echo identical' \
  'provider-setup=python3 "$ROOT/tools/wine-nvk/test_setup.py" --runtime "$WORK/wine-provider" --work "$WORK/setup-tests"' \
  'provider-renderer=python3 "$ROOT/tools/wine-nvk/test_provider_renderer.py"' \
  'air-runtime=AIR_RUNTIME="$CHECK/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/air-runtime/libLLVM.dylib" python3 "$ROOT/tools/test_air_runtime.py"' \
  'zink-lifetime=python3 "$ROOT/tools/test_zink_iosurface_lifetime.py" --output "$WORK/zink-lifetime"'
cat "$RECORDS/verification.json"
cp -R "$WORK/logs" "$RECORDS/fetch-logs"
cp -R "$WORK/tests" "$RECORDS/test-logs"
for part in kernel nvk userland; do
  find "$IN/$part" -type f \( -name '*.txt' -o -name '*.json' -o -name '*.err' -o -name '*.log' \) -print0 |
    while IFS= read -r -d '' file; do
      mkdir -p "$RECORDS/components/$(dirname "${file#"$IN/"}")"
      cp "$file" "$RECORDS/components/${file#"$IN/"}"
    done
done
cp "$IN/optional/audio/BUILD-INFO.txt" "$IN/optional/webkit/BUILD.json" "$RECORDS/"
COPYFILE_DISABLE=1 tar -C "$RECORDS" -czf "$WORK/build-records.tar.gz" .
