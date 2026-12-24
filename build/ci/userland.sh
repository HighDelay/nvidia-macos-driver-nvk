#!/bin/bash
set -euo pipefail
. "$(dirname "$0")/common.sh"
use_rust
export NULLMOTH_BUILD_HOST=local NULLMOTH_BUILD_ROOT=$WORK/root NULLMOTH_RUST_VERSION=$RUST_VERSION
NULLMOTH_RUST_BIN=$(dirname "$(rustup which --toolchain "$RUST_VERSION" rustc)")
export NULLMOTH_RUST_BIN ROOT OUT WORK
mkdir -p "$NULLMOTH_BUILD_ROOT/build/gpu-src"
fetch_mesa "$NULLMOTH_BUILD_ROOT/build/gpu-src/mesa"
run_parallel "$WORK/logs" \
  'plugin=cd "$ROOT"; bash build/build_plugin_release.sh HEAD "$OUT/plugin"' \
  'translator=cd "$ROOT"; bash build/build_xlate_release.sh HEAD "$OUT/translator"' \
  'translator-debug=PATH=$NULLMOTH_RUST_BIN:$PATH; CARGO_PROFILE_DEV_DEBUG=0 cargo build --locked --manifest-path "$ROOT/translator/wrapper/Cargo.toml" --target-dir "$WORK/translator-debug"'
codesign --force --sign - --timestamp=none "$OUT/plugin/NVMTLDriver"
codesign --verify --strict "$OUT/plugin/NVMTLDriver"
export LIBRARY=$OUT/translator/libnvmtl_translate.dylib
export DEPS=$NULLMOTH_BUILD_ROOT/build/xlate-release/target/x86_64-apple-darwin/release/deps
export PATH=$NULLMOTH_RUST_BIN:$PATH
run_parallel "$WORK/tests" \
  'gl-translation=python3 "$ROOT/tools/test_gl_translation.py" "$WORK/translator-debug/debug/libnvmtl_translate.dylib" --spirv-val "$CONDA_PREFIX/bin/spirv-val" --spirv-as "$CONDA_PREFIX/bin/spirv-as"' \
  'raster-rate=python3 "$ROOT/tools/test_raster_rate_caps.py" "$LIBRARY" --spirv-val "$CONDA_PREFIX/bin/spirv-val"' \
  'resource-phi=python3 "$ROOT/tools/test_resource_phi_fold.py" --deps "$DEPS"'
pack userland
