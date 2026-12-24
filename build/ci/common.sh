ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
. "$ROOT/build/ci/release.env"
WORK=${RELEASE_WORK:-$HOME/nvk-release}
OUT=$WORK/out
JOBS=$(sysctl -n hw.ncpu)
RUST_VERSION=1.100.1
export JOBS
mkdir -p "$WORK" "$OUT"

die() { echo "STOP: $*" >&2; exit 1; }

fetch_commit() {
  local dir=$1 url=$2 commit=$3
  shift 3
  git init -q "$dir"
  git -C "$dir" remote add origin "$url"
  if [ "$#" -gt 0 ]; then
    git -C "$dir" sparse-checkout set --no-cone "$@"
    git -C "$dir" fetch -q --depth 1 --filter=blob:none origin "$commit"
  else
    git -C "$dir" fetch -q --depth 1 origin "$commit"
  fi
  git -C "$dir" checkout -q --detach FETCH_HEAD
  [ "$(git -C "$dir" rev-parse HEAD)" = "$commit" ] || die "$url is not at $commit"
}

fetch_file() {
  local url=$1 path=$2 sha=$3
  curl -fsSL --retry 5 -o "$path" "$url"
  echo "$sha  $path" | shasum -a 256 -c - >/dev/null || die "unexpected digest for $url"
}

fetch_nvidia_620() {
  fetch_commit "$1" https://github.com/NVIDIA/open-gpu-kernel-modules.git e6a2e01579fbbd1ca2ed43fef2ee2589e9bd8bd9
}

fetch_nvidia_610() {
  fetch_commit "$1" https://github.com/NVIDIA/open-gpu-kernel-modules.git e4a5faa2567f28c8eabe0ebb6422b6d0abcf37eb
}

fetch_mesa() {
  fetch_commit "$1" https://gitlab.freedesktop.org/mesa/mesa.git "$(cat "$ROOT/nvk/MESA_BASE")"
}

fetch_vulkan_headers() {
  fetch_commit "$1" https://github.com/KhronosGroup/Vulkan-Headers.git c46850864f4661461b0f6cb9922c058ffea4915e
}

link_tools() {
  local dir=$1 tool program
  shift
  mkdir -p "$dir"
  for tool in "$@"; do
    program=$CONDA_PREFIX/bin/$tool
    [ "$tool" != pkg-config ] || program=$program.bin
    [ -x "$program" ] || die "the tool environment has no $tool"
    printf '#!/bin/bash\nexec "%s" "$@"\n' "$program" > "$dir/$tool"
    chmod +x "$dir/$tool"
  done
  [ -x "$CONDA_PREFIX/bin/m4" ] || die "the tool environment has no m4"
  export M4=$CONDA_PREFIX/bin/m4
}

use_rust() {
  rustup toolchain install "$RUST_VERSION" --profile minimal --component llvm-tools --component rustfmt --target x86_64-apple-darwin
  export RUSTUP_TOOLCHAIN=$RUST_VERSION
  mkdir -p "$(rustc --print target-libdir --target x86_64-apple-darwin)/self-contained"
}

system_zlib_pkgconfig() {
  mkdir -p "$1"
  cat > "$1/zlib.pc" <<'PC'
Name: zlib
Description: macOS system zlib
Version: 1.2.12
Libs: -lz
Cflags:
PC
}

run_parallel() {
  local logs=$1 pids=() names=() entry name i failed=0
  shift
  mkdir -p "$logs"
  for entry in "$@"; do
    name=${entry%%=*}
    /bin/bash -euo pipefail -c "${entry#*=}" > "$logs/$name.log" 2>&1 &
    pids+=("$!")
    names+=("$name")
  done
  for i in "${!pids[@]}"; do
    if wait "${pids[$i]}"; then echo "ok   ${names[$i]}: $(tail -1 "$logs/${names[$i]}.log")"
    else echo "FAIL ${names[$i]}"; tail -60 "$logs/${names[$i]}.log"; failed=1; fi
  done
  return "$failed"
}

pack() {
  mkdir -p "$WORK/artifact"
  COPYFILE_DISABLE=1 tar -C "$OUT" -cf "$WORK/artifact/$1.tar" .
}
