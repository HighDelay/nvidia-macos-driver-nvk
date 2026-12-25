#!/bin/bash
set -euo pipefail
. "$(dirname "$0")/common.sh"
SOURCE=$WORK/nvidia-620
TREE=$WORK/rm/ogkm-620.70.06
mkdir -p "$WORK/rm"
fetch_nvidia_620 "$SOURCE"
export ROOT SOURCE WORK
bash "$ROOT/build/build_rm620.sh" "$WORK/rm" "$SOURCE"
bash "$ROOT/build/build_kms620.sh" "$WORK/rm"
export TREE OUT
run_parallel "$WORK/logs" \
  'nvrm=bash "$ROOT/build/build_nvrm.sh" "$ROOT/kexts/NVRM" "$TREE" "$OUT/nvrm"' \
  'fb=OGKM="$TREE" bash "$ROOT/build/fb_build.sh" "$ROOT/kexts" "$OUT/fb"' \
  'accel=OGKM="$TREE" bash "$ROOT/build/accel_build_all.sh" "$ROOT/kexts/NVRM" "$OUT/accel"' \
  'agdc=bash "$ROOT/build/build_agdc.sh" "$ROOT/kexts/NVRMAGDC" "$OUT/agdc"'
bash "$ROOT/build/check_kext_libraries.sh" "$OUT/nvrm/NVRM.kext" "$OUT/fb/NVRMFB.kext" \
  "$OUT/accel/15/NVAccel.kext" "$OUT/accel/26/NVAccel.kext" "$OUT/agdc/NVRMAGDC.kext"
run_parallel "$WORK/tests" \
  'patch-chain=bash "$ROOT/tools/test_patch_chain.sh" "$SOURCE"' \
  'dvi-yuv420=python3 "$ROOT/tools/test_kapi_yuv420.py" --ogkm "$SOURCE"' \
  'vblank-restore=python3 "$ROOT/tools/test_modeset_vblank_restore.py" --ogkm "$SOURCE"'
find "$OUT" -name '*.o' -delete
cp "$TREE/.nm-source.json" "$OUT/nvidia-source.json"
pack kernel
