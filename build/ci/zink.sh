#!/bin/bash
set -euo pipefail
. "$(dirname "$0")/common.sh"
link_tools "$WORK/tools" python3 meson ninja bison flex pkg-config glslangValidator
system_zlib_pkgconfig "$WORK/pkgconfig"
fetch_mesa "$WORK/mesa"
export PATH=$WORK/tools:$PATH PKG_CONFIG_LIBDIR=$WORK/pkgconfig ZINK_BUILD_JOBS=$JOBS
bash "$ROOT/build/build_zink.sh" "$WORK/mesa" "$WORK/zink-build" "$OUT/zink"
pack zink
