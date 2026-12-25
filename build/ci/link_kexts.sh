#!/bin/bash
set -euo pipefail
PACKAGE=$(cd "${1:?pkgroot}" && pwd)
LILU=$(cd "${2:?Lilu.kext}" && pwd)
MAJOR=$(sw_vers -productVersion | cut -d. -f1)
LINK=$(mktemp -d /private/var/tmp/nvk-link.XXXXXX)
KERNEL=/System/Library/Kernels/kernel
COLLECTIONS=/System/Library/KernelCollections
ARGS=(--allow-missing-kdk)
[ ! -f "$KERNEL" ] || ARGS+=(--kernel "$KERNEL")
CORE=("$PACKAGE/Library/Extensions/NVRM.kext" "$PACKAGE/Library/Extensions/NVRMFB.kext"
  "$PACKAGE/Library/Extensions/NVRMAGDC.kext" "$PACKAGE/Library/NullMoth/kexts/$MAJOR/NVAccel.kext")

link() {
  local name=$1 repo=$LINK/$1/repo kext id listing
  shift
  mkdir -p "$repo"
  for kext in "$@"; do cp -R "$kext" "$repo/"; done
  sudo chown -R root:wheel "$repo"
  sudo chmod -R go-w "$repo"
  if ! sudo kmutil create -n aux --volume-root / "${ARGS[@]}" -B "$COLLECTIONS/BootKernelExtensions.kc" \
      -S "$COLLECTIONS/SystemKernelExtensions.kc" --repository "$repo" -A "$LINK/$name/aux.kc" -z > "$LINK/$name/log" 2>&1; then
    echo "FAIL $name"; tail -40 "$LINK/$name/log"; return 1
  fi
  listing=$(kmutil inspect -a x86_64 -A "$LINK/$name/aux.kc")
  for kext in "$@"; do
    id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$kext/Contents/Info.plist")
    printf '%s\n' "$listing" | grep -Fq "$id" || { echo "FAIL $name: $id is not in the collection"; cat "$LINK/$name/log"; return 1; }
  done
  echo "ok   macOS $MAJOR $name: $# kexts linked"
}

sw_vers
failed=0
link core "${CORE[@]}" || failed=1
link intel-panel "${CORE[@]}" "$PACKAGE/Optional/NMIntelFB.kext" || failed=1
link amd-panel "${CORE[@]}" "$PACKAGE/Optional/NMGopFB.kext" || failed=1
link audio "${CORE[@]}" "$PACKAGE/Optional/NMXAudio.kext" || failed=1
link webkit "${CORE[@]}" "$LILU" "$PACKAGE/Optional/NVWebKitFixup/NVWebKitFixup.kext" || failed=1
exit "$failed"
