#!/bin/bash
set -euo pipefail
. "$(dirname "$0")/common.sh"
export WORK ROOT OUT RELEASE_VERSION
export -f fetch_commit fetch_file die
run_parallel "$WORK/logs" \
  'liberator=fetch_commit "$WORK/liberator" https://github.com/nullmoth/liberator.git edd4489e4ab62dbdbdda5ab593efc1ffeb382d9f; echo fetched' \
  'freebsd=fetch_commit "$WORK/freebsd" https://github.com/freebsd/freebsd-src.git 628422c36c6f88bf36992fc117fbb8f79a50647a "/sys/*" "!/sys/contrib/*" "/sys/contrib/ck/"; echo fetched' \
  'kernel-sdk=fetch_commit "$WORK/MacKernelSDK" https://github.com/acidanthera/MacKernelSDK.git 3f750085caa17ec3a7880f11c11bf4f48cd6a164; echo fetched' \
  'lilu=fetch_file https://github.com/acidanthera/Lilu/releases/download/1.7.2/Lilu-1.7.2-DEBUG.zip "$WORK/lilu.zip" e95df95d82e8b151047abf359ecd9c853755c59293e19dfcc3907da8fbd8cf89; mkdir "$WORK/lilu"; ditto -xk "$WORK/lilu.zip" "$WORK/lilu"; echo fetched'
run_parallel "$WORK/builds" \
  'audio=bash "$ROOT/kexts/NMXAudio/build.sh" "$WORK/liberator" "$WORK/freebsd" "$ROOT" "$OUT/audio"' \
  'webkit=bash "$ROOT/kexts/NVWebKitFixup/build.sh" "$WORK/lilu/Lilu.kext" "$WORK/MacKernelSDK" "$OUT/webkit"' \
  'arm=python3 "$ROOT/build/package_arm_apps.py" --output "$OUT/arm" --version "$RELEASE_VERSION"'
run_parallel "$WORK/tests" \
  'webkit-policy=python3 "$ROOT/tools/test_webkit_fixup_policy.py"' \
  'webkit-hooks=python3 "$ROOT/tools/test_webkit_fixup_hooks.py"' \
  'webkit-compatibility=python3 "$ROOT/tools/test_webkit_fixup_compatibility.py"'
cp -R "$WORK/lilu/Lilu.kext" "$OUT/Lilu.kext"
pack optional
