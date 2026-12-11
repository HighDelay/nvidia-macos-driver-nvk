#!/bin/bash
set -u
# runs as root: tools resolve through a fixed PATH, never one the caller exported
PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH
HERE=$(cd "$(dirname "$0")" && pwd)
INTEL_PANEL_CHOICE=ask
LANG_CHOICE=""
AMD_PANEL_CHOICE=ask
AUDIO_CHOICE=ask
DLSS_CHOICE=ask
LOCAL_AI_CHOICE=ask
WEBKIT_CHOICE=ask
EFI_TARGET=""
[ "${NULLMOTH_DLSS:-0}" != 1 ] || DLSS_CHOICE=yes
case "${NULLMOTH_AI:-}" in
  1) LOCAL_AI_CHOICE=yes;;
  0) LOCAL_AI_CHOICE=no;;
  "") ;;
  *) echo "STOP: NULLMOTH_AI must be 1 or 0" >&2; exit 2;;
esac
while [ "$#" != 0 ]; do
  case "$1" in
    --payload)
      [ "$#" -ge 2 ] && [ -d "$2" ] || { echo "STOP: --payload requires an existing package directory" >&2; exit 2; }
      HERE=$(cd "$2" && pwd) || exit 2; shift 2;;
    --lang=en|--lang=zh|--lang=vi) LANG_CHOICE=${1#*=}; shift;;
    --dlss=wine) DLSS_CHOICE=wine; shift;;
    --dlss=yes) DLSS_CHOICE=yes; shift;;
    --dlss=no) DLSS_CHOICE=no; shift;;
    --local-ai=yes) LOCAL_AI_CHOICE=yes; shift;;
    --local-ai=no) LOCAL_AI_CHOICE=no; shift;;
    --audio=yes) AUDIO_CHOICE=yes; shift;;
    --audio=no) AUDIO_CHOICE=no; shift;;
    --intel-panel=yes) INTEL_PANEL_CHOICE=yes; shift;;
    --intel-panel=no) INTEL_PANEL_CHOICE=no; shift;;
    --amd-panel=yes) AMD_PANEL_CHOICE=yes; shift;;
    --amd-panel=no) AMD_PANEL_CHOICE=no; shift;;
    --webkit-fixup=manual|--webkit-fixup=auto|--webkit-fixup=skip) WEBKIT_CHOICE=${1#*=}; shift;;
    --efi-target)
      [ "$#" -ge 2 ] && [ -n "$2" ] || { echo "STOP: --efi-target requires diskXsY or a mounted EFI/OC path" >&2; exit 2; }
      EFI_TARGET=$2; shift 2;;
    *) echo "STOP: expected --payload directory, --lang=en|zh|vi, --intel-panel=yes|no, --amd-panel=yes|no, --audio=yes|no, --dlss=yes|no|wine, --local-ai=yes|no, --webkit-fixup=manual|auto|skip or --efi-target target" >&2; exit 2;;
  esac
done
valid_lang() { case "${1:-}" in en|zh|vi) return 0;; *) return 1;; esac; }
choose_language() {
  local answer=""
  valid_lang "$LANG_CHOICE" && return 0
  if valid_lang "${NULLMOTH_LANG:-}"; then LANG_CHOICE=$NULLMOTH_LANG; return 0; fi
  LANG_CHOICE=en
  [ -t 0 ] || return 0
  printf '\n  1) English [default]  2) 中文  3) Tiếng Việt\n  Language / 语言 / Ngôn ngữ [1]: '
  IFS= read -r answer || answer=""
  answer=${answer//[[:space:]]/}
  case "$answer" in
    2|zh|ZH|中文) LANG_CHOICE=zh;;
    3|vi|VI|Tiếng*|tiếng*) LANG_CHOICE=vi;;
  esac
}
load_language_file() {
  local code=$1 folder=$2 listed expected actual
  listed=$(grep -E "^[0-9a-fA-F]{64} [ *](\./)?lang/$code\.sh\$" "$HERE/SHA256SUMS" 2>/dev/null) || return 1
  [ "$(printf '%s\n' "$listed" | wc -l | tr -d ' ')" = 1 ] || return 1
  [ -f "$HERE/lang/$code.sh" ] && [ ! -L "$HERE/lang/$code.sh" ] || return 1
  cp "$HERE/lang/$code.sh" "$folder/$code.sh" || return 1
  expected=$(printf '%s' "${listed%% *}" | tr 'A-F' 'a-f')
  actual=$(shasum -a 256 "$folder/$code.sh" | awk '{print $1}') || return 1
  [ "$actual" = "$expected" ] || return 1
  . "$folder/$code.sh"
}
load_languages() {
  local folder code codes=en
  [ "$LANG_CHOICE" = en ] || codes="en $LANG_CHOICE"
  folder=$(mktemp -d /var/tmp/nullmoth-lang.XXXXXX) && [ -d "$folder" ] || return 1
  for code in $codes; do
    load_language_file "$code" "$folder" || { rm -rf "$folder"; return 1; }
  done
  rm -rf "$folder"
}
msg() {
  local key=$1 var
  shift
  var=MSG_$key
  [ -n "${!var+x}" ] || { printf '%s' "$key"; return 0; }
  printf -- "${!var}" "$@"
}
say() { msg "$@"; echo; }
choose_language
load_languages || { echo "   STOP: the language files in $HERE/lang are missing or do not match SHA256SUMS: re-download the package" >&2; exit 1; }
KEXTS="NVRM NVAccel NVRMFB NVRMAGDC"
SOURCE_PACKAGE=$HERE
REMOVED_KEXTS=""
EXT=/Library/Extensions; GB=/Library/GPUBundles; FW=/Library/NullMoth/nvfw; FWOLD=/Users/Shared/nvfw
AUDIO_MARKER=/Library/NullMoth/nvidia-audio.sha256
# Only a root-owned record matching the installed binary grants this installer
# ownership. An independently installed or subsequently replaced audio driver
# remains external. Keep this helper identical in install.sh and uninstall.sh.
audio_managed() {
  local p meta owner mode expected actual
  [ -f "$AUDIO_MARKER" ] && [ -d "$EXT/NMXAudio.kext" ] || return 1
  for p in /Library/NullMoth "$AUDIO_MARKER" "$EXT/NMXAudio.kext"; do
    [ ! -L "$p" ] || return 1
    meta=$(stat -f '%u %Lp' "$p" 2>/dev/null) || return 1
    owner=${meta%% *}; mode=${meta#* }
    [ "$owner" = 0 ] || return 1
    case "$mode" in *[2367]?|*[2367]) return 1;; esac
  done
  p="$EXT/NMXAudio.kext/Contents/MacOS/NMXAudio"
  [ -f "$p" ] && [ ! -L "$p" ] || return 1
  expected=$(cat "$AUDIO_MARKER") || return 1
  [ "${#expected}" = 64 ] || return 1
  case "$expected" in *[!0-9a-f]*) return 1;; esac
  actual=$(shasum -a 256 "$p" | awk '{print $1}') || return 1
  [ "$expected" = "$actual" ]
}
KC=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
K=/System/Library/Kernels/kernel
# macOS 13+ kmutil refuses to build any kernel collection without a Kernel Debug Kit matching the build unless it is told
# --allow-missing-kdk. The auxiliary collection only links against the boot and system collections already on disk.
KARG=(--allow-missing-kdk); [ -f "$K" ] && KARG+=(--kernel "$K")
KB=/System/Library/KernelCollections/BootKernelExtensions.kc
KS=/System/Library/KernelCollections/SystemKernelExtensions.kc
BK=""; LOCKDIR=/Library/NullMoth/install.lock; LOCK_HELD=0; LOCK_RELEASE_OK=1; LOCK_ID=""
INSTALLING=0; NEWKC=""; STAGE=""
release_install_lock() {
  if [ "$LOCK_HELD" = 1 ] && [ "$LOCK_RELEASE_OK" = 1 ]; then
    if [ -z "$LOCK_ID" ] || [ -L "$LOCKDIR" ] || [ ! -d "$LOCKDIR" ] ||
       [ "$(stat -f '%d:%i' "$LOCKDIR" 2>/dev/null)" != "$LOCK_ID" ]; then
      echo "   NOTE: $(msg GUARD_IDENTITY_CHANGED)" >&2
      return
    fi
    rm -f "$LOCKDIR/owner" "$LOCKDIR/installing"
    rmdir "$LOCKDIR" || echo "   NOTE: $(msg LOCK_RELEASE_FAILED)" >&2
    LOCK_HELD=0
  elif [ "$LOCK_HELD" = 1 ]; then
    echo "   NOTE: $(msg GUARD_RETAINED)" >&2
  fi
}

rollback_install() {
  local failed=0 k b restore_kexts="$KEXTS $REMOVED_KEXTS"
  # A later process recovering a stale guard has not detected PRIMARY yet.
  if [ -f "$BK/primary-selector-used" ]; then
    case " $restore_kexts " in *' NVPrimarySelector '*) ;; *) restore_kexts="$restore_kexts NVPrimarySelector";; esac
  fi
  if [ -f "$BK/intel-panel-touched" ]; then
    case " $restore_kexts " in *' NMIntelFB '*) ;; *) restore_kexts="$restore_kexts NMIntelFB";; esac
  fi
  if [ -f "$BK/amd-panel-touched" ]; then
    case " $restore_kexts " in *' NMGopFB '*) ;; *) restore_kexts="$restore_kexts NMGopFB";; esac
  fi
  if [ -f "$BK/audio-touched" ]; then
    case " $restore_kexts " in *' NMXAudio '*) ;; *) restore_kexts="$restore_kexts NMXAudio";; esac
  fi
  [ -z "$NEWKC" ] || rm -f "$NEWKC" || failed=1
  for k in $restore_kexts; do
    rm -rf "$EXT/$k.kext" || failed=1
    [ ! -e "$BK/$k.kext" ] || ditto "$BK/$k.kext" "$EXT/$k.kext" || failed=1
  done
  for b in NVMTLDriver.bundle NVIDIAShared.bundle nvmtl NVKZinkGLDriver.bundle nvmtl-allow.txt; do
    rm -rf "$GB/$b" || failed=1
    [ ! -e "$BK/$b" ] || ditto "$BK/$b" "$GB/$b" || failed=1
  done
  rm -rf /Library/NullMoth/kexts "$FW" || failed=1
  [ ! -d "$BK/kexts" ] || ditto "$BK/kexts" /Library/NullMoth/kexts || failed=1
  # Restore the firmware to both locations: a driver older than this one looks for it in /Users/Shared.
  # /Users/Shared is writable by every account, so the old location is written only when root creates it here:
  # mkdir -p adopted a folder or symlink another account had put there and ditto then wrote through it as root.
  # mkdir without -p fails on anything that exists, and a root-owned folder in the sticky parent cannot be swapped.
  [ ! -d "$BK/nvfw" ] || ditto "$BK/nvfw" "$FW" || failed=1
  [ ! -d "$BK/nvfw" ] || ! mkdir -m 0755 "$FWOLD" 2>/dev/null || ditto "$BK/nvfw" "$FWOLD" || failed=1
  if [ -f "$BK/AuxiliaryKernelExtensions.kc" ]; then cp -p "$BK/AuxiliaryKernelExtensions.kc" "$KC" || failed=1
  else rm -f "$KC" || failed=1; fi
  if [ -f "$BK/os-major" ]; then cp -p "$BK/os-major" /Library/NullMoth/os-major || failed=1
  else rm -f /Library/NullMoth/os-major || failed=1; fi
  # the version record follows the files it describes, or Send logs names a version that is not installed
  if [ -f "$BK/driver-version" ]; then cp -p "$BK/driver-version" /Library/NullMoth/driver-version || failed=1
  else rm -f /Library/NullMoth/driver-version || failed=1; fi
  if [ -f "$BK/audio-touched" ]; then
    rm -f "$AUDIO_MARKER" || failed=1
    [ ! -f "$BK/nvidia-audio.sha256" ] || cp -p "$BK/nvidia-audio.sha256" "$AUDIO_MARKER" || failed=1
  fi
  return "$failed"
}
step() { echo; echo "== $*"; }; ok() { echo "   ok  $*"; }
boot_sec() { sysctl -n kern.boottime 2>/dev/null | sed -E 's/.*sec = ([0-9]+),.*/\1/'; }
# kern.boottime is derived from the clock and moves when the clock is corrected after boot, so "the same boot" allows
# 60 s of drift (review: an exact match could take a live install for a dead one and roll its files back mid-install).
same_boot() { local a=$1 b; b=$(boot_sec); [ -n "$a" ] && [ -n "$b" ] && [ $((a > b ? a - b : b - a)) -le 60 ]; }
# the pid is still the installer (pid numbers are reused): its command line names this script
is_installer_pid() { ps -o command= -p "$1" 2>/dev/null | grep -Eq '(nullmoth-install|/install)\.sh'; }
# A guard left by an install that was killed outright (power loss, a forced quit, a restart mid-install) stopped every
# later install with "installer guard already exists" until someone removed it by hand (3 reports and chat, 10-12).
# The guard now records its owner (pid, boot) and, once files start changing, the backup it can be restored from.
# A guard whose owner is gone is recovered: rolled back from that backup if it had started changing files, then cleared.
# A live install, or one whose own restore failed (restore-incomplete), still stops.
recover_stale_guard() {
  local g=$LOCKDIR o=$LOCKDIR/owner pid="" boot="" bk=""
  [ -d "$g" ] && [ ! -L "$g" ] && [ "$(stat -f '%u' "$g" 2>/dev/null)" = 0 ] || return 0
  [ ! -e "$g/restore-incomplete" ] || die "$(msg LAST_INSTALL_NOT_RESTORED)"
  if [ -f "$o" ] && [ ! -L "$o" ]; then
    pid=$(sed -n 's/^pid=\([0-9][0-9]*\)$/\1/p' "$o" | head -1); boot=$(sed -n 's/^boot=\([0-9][0-9]*\)$/\1/p' "$o" | head -1)
    bk=$(sed -n 's/^bk=\(.*\)$/\1/p' "$o" | head -1)
    if [ -n "$pid" ] && same_boot "$boot" && kill -0 "$pid" 2>/dev/null && is_installer_pid "$pid"; then return 0; fi
  else
    # a guard from 1.14.7 or earlier has no owner record: an install cannot outlive a restart, so one older than this boot is stale
    [ "$(stat -f '%m' "$g" 2>/dev/null || echo 0)" -lt $(( $(boot_sec) - 60 )) ] || return 0
  fi
  echo "   NOTE: $(msg GUARD_RECOVERING)"
  if [ -e "$g/installing" ]; then
    case "$bk" in /Library/NullMoth/backup-*) ;; *) die "$(msg INTERRUPTED_BACKUP_NOT_RECORDED)";; esac
    [ -d "$bk" ] && [ ! -L "$bk" ] || die "$(msg INTERRUPTED_BACKUP_MISSING "$bk")"
    BK=$bk
    if ! rollback_install; then : > "$g/restore-incomplete"; die "$(msg INTERRUPTED_RESTORE_FAILED "$bk")"; fi
    echo "   ok  $(msg OK_INTERRUPTED_ROLLED_BACK "$bk")"; BK=""
  fi
  rm -f "$o" "$g/installing"; rmdir "$g" 2>/dev/null || die "$(msg GUARD_CLEAR_FAILED)"
}
die() {
  echo "   STOP: $*" >&2
  if [ "$INSTALLING" = 1 ]; then
    if rollback_install; then echo "   $(msg PREVIOUS_RESTORED "$BK")" >&2
    else LOCK_RELEASE_OK=0; : > "$LOCKDIR/restore-incomplete" 2>/dev/null; echo "   $(msg RESTORE_INCOMPLETE "$BK")" >&2; fi
  fi
  exit 1
}

# Keep diagnostic output bounded while retaining the copy command's exit status.
backup_copy() {
  local component=$1; shift
  "$@" 2>&1 | tail -c 4096 > "$T/backup-error.log"
  local status=("${PIPESTATUS[@]}")
  if [ "${status[0]}" != 0 ] || [ "${status[1]}" != 0 ]; then
    printf '   BACKUP-DIAGNOSTIC component=%s command-status=%s capture-status=%s stderr-tail-limit=4096\n' "$component" "${status[0]}" "${status[1]}" >&2
    [ ! -f "$T/backup-error.log" ] || cat "$T/backup-error.log" >&2
    echo >&2
    die "$(msg BACKUP_FAILED "$component")"
  fi
}
finish_install() { [ -z "$STAGE" ] || rm -rf "$STAGE"; release_install_lock; }
trap finish_install EXIT
trap 'die "$(msg INTERRUPTED HUP)"' HUP
trap 'die "$(msg INTERRUPTED INT)"' INT
trap 'die "$(msg INTERRUPTED TERM)"' TERM

[ "$(id -u)" -eq 0 ] || die "$(msg RUN_WITH_SUDO)"
step "$(msg STEP_THIS_MAC)"
[ "$(uname -m)" = x86_64 ] || die "$(msg INTEL_ONLY)"
v=$(sw_vers -productVersion); MAJ=${v%%.*}
BUILD=$(sw_vers -buildVersion)
printf '%s\n' "$BUILD" | grep -Eq '^[0-9]+[A-Za-z][A-Za-z0-9]+$' || die "$(msg CANNOT_IDENTIFY_BUILD)"
case $MAJ in 15|26) ;; *) die "$(msg UNSUPPORTED_MACOS "$v")";; esac
# NVAccel is the one kext built per macOS: Tahoe made the IOAcceleratorFamily2 methods it inherits private (see
# kexts/NVRM/accel/gen_tahoe_fwd.py). The other three kexts are the same binaries on 15 and 26.
VAR="$HERE/Library/NullMoth/kexts/$MAJ"; [ -d "$VAR/NVAccel.kext" ] || die "$(msg NO_ACCEL_FOR_OS "$MAJ")"
kpath() {
  case "$1" in
    NVAccel) echo "$VAR/NVAccel.kext";;
    NVPrimarySelector) echo "$SELECTOR_SOURCE";;
    NMIntelFB) echo "$HERE/Optional/NMIntelFB.kext";;
    NMGopFB) echo "$HERE/Optional/NMGopFB.kext";;
    NMXAudio) echo "$HERE/Optional/NMXAudio.kext";;
    *) echo "$HERE/Library/Extensions/$1.kext";;
  esac
}
ioreg -r -c IOPCIDevice -d 1 | grep -q '"vendor-id" = <de100000>' || die "$(msg NO_NVIDIA_GPU)"
# The driver runs the cards NVIDIA's GSP firmware supports (Turing and later). The same list the Windows builder uses
# (open-gpu-kernel-modules 620.70.06: 615's list + 2BBD RTX PRO 5500 Blackwell, 2E13 RTX Spark N1X; the datacenter
# VR NVL72 3041 left out like the other datacenter parts). Installing it for an older card (GTX 10 and before)
# would switch the firmware screen off and leave nothing to draw: those PCs run macOS in basic display instead.
SUPPORTED_IDS="
1E02 1E04 1E07 1E30 1E36 1E78 1E81 1E82 1E84 1E87 1E89 1E90 1E91 1E93 1EB0 1EB1 1EB5 1EB6 1EC2 1EC7 1ED0 1ED1 1ED3
1EF5 1F02 1F03 1F06 1F07 1F08 1F0A 1F10 1F11 1F12 1F14 1F15 1F36 1F42 1F47 1F50 1F51 1F54 1F55 1F76 1F82 1F83 1F91
1F95 1F96 1F97 1F98 1F99 1F9C 1F9D 1F9F 1FA0 1FB0 1FB1 1FB2 1FB6 1FB7 1FB8 1FB9 1FBA 1FBB 1FBC 1FDD 1FF0 1FF2 1FF9
2182 2184 2187 2188 2191 2192 21C4 21D1 2203 2204 2206 2207 2208 220A 2216 2230 2231 2232 2233 2414 2420 2438 2460
2482 2484 2486 2487 2488 2489 249C 249D 24A0 24B0 24B1 24B6 24B7 24B8 24B9 24BA 24BB 24C7 24C9 24DC 24DD 24E0 24FA
2503 2504 2507 2508 2520 2521 2523 2531 2544 2560 2563 2571 2582 2584 25A0 25A2 25A5 25A6 25A7 25A9 25AA 25AB 25AC
25AD 25B0 25B2 25B8 25B9 25BA 25BB 25BC 25BD 25E0 25E2 25E5 25EC 25ED 25F9 25FA 25FB 2684 2685 2689 26B1 26B2 26B3
2702 2704 2705 2709 2717 2730 2757 2770 2782 2783 2786 2788 27A0 27B0 27B1 27B2 27BA 27BB 27E0 27FB 2803 2805 2808
2820 2822 2838 2860 2882 28A0 28A1 28A3 28B0 28B8 28B9 28BA 28BB 28E0 28E1 28E3 28F8 2B85 2B87 2B8C 2BB1 2BB3 2BB4
2BB5 2BB9 2BBD 2C02 2C05 2C09 2C18 2C19 2C31 2C33 2C34 2C38 2C39 2C3A 2C58 2C59 2C77 2C79 2D04 2D05 2D18 2D19 2D30
2D39 2D58 2D59 2D79 2D83 2D98 2DB8 2DB9 2DD8 2DF9 2E03 2E06 2E12 2E13 2F04 2F06 2F18 2F38 2F58
"
NV_IDS=$(ioreg -r -c IOPCIDevice -d 1 | awk '/"vendor-id" = <de100000>/{nv=1} /"device-id" = </{ if (match($0, /<[0-9a-f]+>/)) d=substr($0, RSTART+1, 4) }
  /^\+-o|^ *\}/{ if (nv && d != "") print toupper(substr(d,3,2) substr(d,1,2)); nv=0; d="" }' | sort -u)
CARD=""; for i in $NV_IDS; do case " $(echo $SUPPORTED_IDS) " in *" $i "*) CARD=$i;; esac; done
# Every device id from 1E00 up is Turing or newer (TU102 is 1E02; Volta and older sit below it), which RM drives through GSP.
# The list above names the GeForce/RTX ids measured so far; a Quadro T1200 laptop (1FBC) was refused as "older".
[ -n "$CARD" ] || for i in $NV_IDS; do case $i in *[!0-9A-F]*|"") ;; *) [ $((16#$i)) -ge $((16#1E00)) ] && CARD=$i;; esac; done
[ -n "$CARD" ] || die "$(msg CARD_UNSUPPORTED "$(echo $NV_IDS)")"
ok "$(msg OK_THIS_MAC "$v")"

step "$(msg STEP_INTEGRITY)"
# The extracted package is usually writable by the logged-in user, so a process running as that user could swap a kext
# between this check and the copy into /Library/Extensions. Check and install a root-owned private copy instead.
SELF=$(cd "$(dirname "$0")" && pwd)
STAGE=$(mktemp -d /var/tmp/nullmoth-package.XXXXXX) && [ -n "$STAGE" ] && [ -d "$STAGE" ] || die "$(msg PRIVATE_COPY_FAILED)"
cp -cR "$HERE" "$STAGE/pkgroot" 2>/dev/null || { rm -rf "$STAGE/pkgroot"; ditto "$HERE" "$STAGE/pkgroot"; } && chown -R root:wheel "$STAGE" && chmod -R go-w "$STAGE" || die "$(msg COPY_PACKAGE_FAILED "$STAGE")"
# shasum follows links: a link to an identical file outside the copy passes the check and can still change later.
while IFS= read -r -d '' link; do
  case "$(readlink "$link")" in /*|..|../*|*/..|*/../*) die "$(msg LINK_LEAVES_PACKAGE "${link#"$STAGE/pkgroot/"}")";; esac
done < <(find "$STAGE/pkgroot" -type l -print0)
[ "$SELF" = "$HERE" ] && SELF="$STAGE/pkgroot"
HERE="$STAGE/pkgroot"
# VAR was set from the original folder before this step, and kpath reads the accelerator kext through it. Point it
# at the private copy too, or that one kernel extension is still taken from the folder the check no longer covers.
VAR="$HERE/Library/NullMoth/kexts/$MAJ"
# --strict: without it shasum skips a malformed line and still reports success
(cd "$HERE" && shasum -a 256 --strict -c SHA256SUMS --quiet) || die "$(msg SUMS_MISMATCH)"
# Hash verification alone ignores files absent from the manifest. Check the
# complete private payload, using a checker whose own bytes were just verified.
[ -f "$HERE/sums_complete.sh" ] && [ ! -L "$HERE/sums_complete.sh" ] && \
  grep -qE '^[0-9a-fA-F]{64} [ *](\./)?sums_complete\.sh$' "$HERE/SHA256SUMS" \
  || die "$(msg NO_SUMS_COMPLETE)"
bash "$HERE/sums_complete.sh" "$HERE" || die "$(msg SUMS_INCOMPLETE)"
for target in 15 26; do
  [ -f "$HERE/Library/NullMoth/kexts/$target/NVAccel.kext/Contents/MacOS/NVAccel" ] && \
    [ -f "$HERE/Library/NullMoth/kexts/$target/NVAccel.kext/Contents/Info.plist" ] || die "$(msg INCOMPLETE_ACCEL "$target")"
done
for code in en zh vi; do
  [ -f "$HERE/lang/$code.sh" ] && [ ! -L "$HERE/lang/$code.sh" ] &&
    grep -qE "^[0-9a-fA-F]{64} [ *](\./)?lang/$code\.sh$" "$HERE/SHA256SUMS" \
    || die "$(msg LANG_FILE_UNCOVERED "lang/$code.sh")"
done
ok "$(msg OK_INTEGRITY)"

GLD_BUNDLE=""
if [ -d "$HERE/Library/GPUBundles/NVKZinkGLDriver.bundle" ]; then
  GLD_BUNDLE=NVKZinkGLDriver.bundle
  selected_gl=$(/usr/libexec/PlistBuddy -c 'Print :IOKitPersonalities:NVAccel:IOGLBundleName' "$VAR/NVAccel.kext/Contents/Info.plist" 2>/dev/null || true)
  [ "$selected_gl" = NVKZinkGLDriver ] || die "$(msg NO_NATIVE_ZINK "$MAJ")"
  [ -x "$HERE/Library/GPUBundles/nvmtl/zink/gld_bundle_probe" ] || die "$(msg GLD_PROBE_MISSING)"
fi
RUNTIME_PREFLIGHT="$SELF/nullmoth-runtime-check.sh"
[ -x "$RUNTIME_PREFLIGHT" ] || die "$(msg RUNTIME_CHECKER_MISSING)"
/bin/bash "$RUNTIME_PREFLIGHT" "$HERE" "$v" || die "$(msg RUNTIME_CANNOT_LOAD)"

require_install_directory() {
  local metadata permissions entry listing grants
  [ ! -L "$1" ] && [ -d "$1" ] || die "$(msg PARENT_NOT_REAL_DIR)"
  metadata=$(stat -f '%u %Lp' "$1" 2>/dev/null) || die "$(msg PARENT_OWNER_UNVERIFIED)"
  case "$metadata" in
    "0 "[0-7][0-7][0-7]|"0 "[0-7][0-7][0-7][0-7]) ;;
    *) die "$(msg PARENT_NOT_ROOT_OWNED)";;
  esac
  permissions=${metadata#* }
  [ $((8#$permissions & 022)) -eq 0 ] || die "$(msg PARENT_WRITABLE)"
  listing=$(ls -lde "$1" 2>/dev/null)
  entry=$(printf '%s\n' "$listing" | head -1 | awk '{print $1}')
  [ -n "$entry" ] || die "$(msg PARENT_ACL_UNREADABLE)"
  # A deny entry only takes access away (some Macs carry "group:everyone deny delete" on /Library); an allow entry can
  # hand another account write access the mode bits above never show, so any allow entry still stops the install and
  # is named in the log.
  case "$entry" in *+*)
    grants=$(printf '%s\n' "$listing" | tail -n +2 | grep -E '^[[:space:]]*[0-9]+:.*[[:space:]]allow[[:space:]]' || true)
    [ -z "$grants" ] || die "$(msg PARENT_ACL_ALLOWS "$1" "$(printf '%s' "$grants" | tr -s ' \n' ' ')")"
    ;;
  esac
}

# The installer owns this guard from preflight through commit/rollback. Never
# remove a pre-existing guard: it may belong to an active or interrupted install.
if [ "${CHECK:-0}" != 1 ]; then
  require_install_directory /Library
  if [ ! -e /Library/NullMoth ] && [ ! -L /Library/NullMoth ]; then
    mkdir -m 755 /Library/NullMoth || die "$(msg CREATE_STATE_DIR)"
  fi
  require_install_directory /Library/NullMoth
  if ! mkdir -m 700 "$LOCKDIR" 2>/dev/null; then
    recover_stale_guard
    mkdir -m 700 "$LOCKDIR" 2>/dev/null || die "$(msg GUARD_EXISTS)"
  fi
  LOCK_HELD=1
  printf 'pid=%s\nboot=%s\n' "$$" "$(boot_sec)" > "$LOCKDIR/owner" || die "$(msg GUARD_OWNER_UNRECORDED)"
  LOCK_ID=$(stat -f '%d:%i' "$LOCKDIR" 2>/dev/null) || die "$(msg GUARD_ID_UNRECORDED)"
  printf '%s\n' "$LOCK_ID" | grep -Eq '^[0-9]+:[0-9]+$' || die "$(msg GUARD_ID_UNAVAILABLE)"
fi

# The portable model name can be spoofed on a Hackintosh, and it does not tell
# us which GPU owns the panel. Ask instead of enabling this framebuffer from it.
AMD_PANEL_PRESENT=0; AMD_PANEL_TOUCHED=0
if [ -d "$EXT/NMGopFB.kext" ] && [ ! -L "$EXT/NMGopFB.kext" ] &&
   [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$EXT/NMGopFB.kext/Contents/Info.plist" 2>/dev/null)" = com.nullmoth.NMGopFB ]; then
  AMD_PANEL_PRESENT=1
fi
if [ "$AMD_PANEL_CHOICE" = ask ] && [ "$AMD_PANEL_PRESENT" = 1 ]; then
  AMD_PANEL_CHOICE=yes
fi
INTEL_PANEL=0; INTEL_PANEL_TOUCHED=0
if [ -e "$EXT/NMIntelFB.kext" ] || [ -L "$EXT/NMIntelFB.kext" ]; then
  [ ! -L "$EXT/NMIntelFB.kext" ] && [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$EXT/NMIntelFB.kext/Contents/Info.plist" 2>/dev/null)" = com.nullmoth.NMIntelFB ] \
    || die "$(msg INTEL_UNIDENTIFIED)"
  [ "$INTEL_PANEL_CHOICE" != ask ] || INTEL_PANEL_CHOICE=yes
fi
if [ "$INTEL_PANEL_CHOICE" = ask ] && [ "$AMD_PANEL_CHOICE" != yes ] && [ -d "$HERE/Optional/NMIntelFB.kext" ]; then
  printf '\n%s\n' '----------------------------------------------------------------------'
  say INTEL_BANNER_TITLE
  printf '%s\n\n' '----------------------------------------------------------------------'
  say INTEL_BANNER_1
  say INTEL_BANNER_2
  say INTEL_BANNER_3
  if [ -t 0 ]; then
    msg INTEL_PROMPT
    answer=""; IFS= read -r answer || answer=""
    case "$answer" in y|Y|yes|YES|Yes) INTEL_PANEL_CHOICE=yes;; *) INTEL_PANEL_CHOICE=no;; esac
  else
    say INTEL_NONINTERACTIVE
    INTEL_PANEL_CHOICE=no
  fi
fi
if [ "$INTEL_PANEL_CHOICE" = yes ] && [ "$AMD_PANEL_CHOICE" = yes ]; then
  die "$(msg PANELS_CONFLICT)"
fi
if [ "$INTEL_PANEL_CHOICE" = yes ]; then
  [ -d "$HERE/Optional/NMIntelFB.kext" ] && [ ! -L "$HERE/Optional/NMIntelFB.kext" ] \
    || die "$(msg INTEL_KEXT_MISSING)"
  [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$HERE/Optional/NMIntelFB.kext/Contents/Info.plist" 2>/dev/null)" = com.nullmoth.NMIntelFB ] \
    || die "$(msg INTEL_IDENTITY_INVALID)"
  codesign --verify --strict "$HERE/Optional/NMIntelFB.kext" || die "$(msg INTEL_SIGNATURE_INVALID)"
  KEXTS="$KEXTS NMIntelFB"; INTEL_PANEL=1; INTEL_PANEL_TOUCHED=1
  ok "$(msg OK_INTEL_SELECTED)"
elif [ -d "$EXT/NMIntelFB.kext" ]; then
  REMOVED_KEXTS="$REMOVED_KEXTS NMIntelFB"; INTEL_PANEL_TOUCHED=1
  ok "$(msg OK_INTEL_REMOVE)"
fi
if [ "$AMD_PANEL_CHOICE" = ask ] && [ "$INTEL_PANEL" = 0 ] && [ -d "$HERE/Optional/NMGopFB.kext" ]; then
  printf '\n%s\n' '----------------------------------------------------------------------'
  say AMD_BANNER_TITLE
  say AMD_BANNER_1
  say AMD_BANNER_2
  if [ -t 0 ]; then
    msg AMD_PROMPT
    answer=""; IFS= read -r answer || answer=""
    case "$answer" in y|Y|yes|YES|Yes) AMD_PANEL_CHOICE=yes;; *) AMD_PANEL_CHOICE=no;; esac
  else
    say AMD_NONINTERACTIVE
    AMD_PANEL_CHOICE=no
  fi
fi
if [ "$AMD_PANEL_CHOICE" = yes ]; then
  [ "$AMD_PANEL_PRESENT" = 1 ] || { [ ! -e "$EXT/NMGopFB.kext" ] && [ ! -L "$EXT/NMGopFB.kext" ]; } \
    || die "$(msg AMD_UNIDENTIFIED)"
  [ -d "$HERE/Optional/NMGopFB.kext" ] && [ ! -L "$HERE/Optional/NMGopFB.kext" ] \
    || die "$(msg AMD_KEXT_MISSING)"
  [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$HERE/Optional/NMGopFB.kext/Contents/Info.plist" 2>/dev/null)" = com.nullmoth.NMGopFB ] \
    || die "$(msg AMD_IDENTITY_INVALID)"
  codesign --verify --strict "$HERE/Optional/NMGopFB.kext" || die "$(msg AMD_SIGNATURE_INVALID)"
  KEXTS="$KEXTS NMGopFB"; AMD_PANEL_TOUCHED=1
  ok "$(msg OK_AMD_SELECTED)"
elif [ "$AMD_PANEL_PRESENT" = 1 ]; then
  REMOVED_KEXTS="$REMOVED_KEXTS NMGopFB"; AMD_PANEL_TOUCHED=1
  ok "$(msg OK_AMD_REMOVE)"
fi
# NMXAudio is a separate, optional HD Audio driver for Tahoe. Never infer an
# opt-in from a detected controller or take ownership of another installation.
AUDIO=0; AUDIO_TOUCHED=0; AUDIO_OWNED=0
audio_managed && AUDIO_OWNED=1
if [ "$AUDIO_CHOICE" = ask ] && [ "$AUDIO_OWNED" = 1 ]; then AUDIO_CHOICE=yes; fi
if [ "$AUDIO_CHOICE" = ask ]; then
  AUDIO_CHOICE=no
  if [ "$MAJ" -ge 26 ] && [ -d "$HERE/Optional/NMXAudio.kext" ] && [ ! -e "$EXT/NMXAudio.kext" ] &&
     ioreg -r -c IOPCIDevice -l -w0 2>/dev/null | grep -q '"class-code" = <00030400>'; then
    printf '\n%s\n' '----------------------------------------------------------------------'
    say AUDIO_BANNER
    printf '%s\n\n' '----------------------------------------------------------------------'
    if [ -t 0 ]; then
      msg AUDIO_PROMPT
      answer=""; IFS= read -r answer || answer=""
      case "$answer" in y|Y|yes|YES|Yes) AUDIO_CHOICE=yes;; esac
    else
      say AUDIO_NONINTERACTIVE
    fi
  fi
fi
if [ "$AUDIO_CHOICE" = yes ]; then
  [ "$MAJ" -ge 26 ] || die "$(msg AUDIO_NEEDS_TAHOE)"
  [ "$AUDIO_OWNED" = 1 ] || { [ ! -e "$EXT/NMXAudio.kext" ] && [ ! -L "$EXT/NMXAudio.kext" ]; } \
    || die "$(msg AUDIO_EXTERNAL)"
  [ -d "$HERE/Optional/NMXAudio.kext" ] && [ ! -L "$HERE/Optional/NMXAudio.kext" ] \
    || die "$(msg AUDIO_KEXT_MISSING)"
  [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$HERE/Optional/NMXAudio.kext/Contents/Info.plist" 2>/dev/null)" = com.nullmoth.NMXAudio ] \
    || die "$(msg AUDIO_IDENTITY_INVALID)"
  ioreg -r -c IOPCIDevice -l -w0 2>/dev/null | grep -q '"class-code" = <00030400>' \
    || die "$(msg AUDIO_NO_CONTROLLER)"
  KEXTS="$KEXTS NMXAudio"; AUDIO=1; AUDIO_TOUCHED=1
  ok "$(msg OK_AUDIO_SELECTED)"
elif [ "$AUDIO_OWNED" = 1 ]; then
  REMOVED_KEXTS="$REMOVED_KEXTS NMXAudio"; AUDIO_TOUCHED=1
  ok "$(msg OK_AUDIO_REMOVE)"
fi
primary_bundle_id() {
 if [ "$1" = NVPrimarySelector ]; then echo org.hackintosh.experimental.NVPrimarySelector
 else echo "com.nullmoth.$1"; fi
}
primary_marker() {
 /usr/libexec/PlistBuddy -c "Print :IOKitPersonalities:$2:IOPropertyMatch:nullmoth-auto-primary" "$1/Contents/Info.plist" 2>/dev/null
}
primary_apply() {
 local bundle=$1 name=$2 plist="$1/Contents/Info.plist" existing
 existing=$(/usr/libexec/PlistBuddy -c "Print :IOKitPersonalities:$name:IOPropertyMatch" "$plist" 2>/dev/null) || existing=''
 if [ -n "$existing" ]; then
  # Do not replace a different PCI/ACPI selection or silently widen its scope.
  [ "$(primary_marker "$bundle" "$name")" = true ] || return 1
  existing=$(/usr/libexec/PlistBuddy -c "Print :IOKitPersonalities:$name:IOPropertyMatch" "$plist") || return 1
  [ "$(printf '%s\n' "$existing" | awk '/ = /{n++}END{print n+0}')" = 1 ] || return 1
 else
  /usr/libexec/PlistBuddy -c "Add :IOKitPersonalities:$name:IOPropertyMatch dict" "$plist" || return 1
  /usr/libexec/PlistBuddy -c "Add :IOKitPersonalities:$name:IOPropertyMatch:nullmoth-auto-primary bool true" "$plist" || return 1
 fi
 codesign --force --sign - "$bundle" && codesign --verify --strict "$bundle"
}
primary_requested() {
 local rm accel
 rm=$(primary_marker "$EXT/NVRM.kext" NVRM) || rm=''
 accel=$(primary_marker "$EXT/NVAccel.kext" NVAccel) || accel=''
 if [ "$rm" = true ] || [ "$accel" = true ]; then
  [ "$rm" = true ] && [ "$accel" = true ] || return 2
  return 0
 fi
 [ "${NM_PRIMARY_GPU:-0}" = 1 ]
}

# An already configured selector is an opt-in that must survive a driver update.
# NM_PRIMARY_GPU=1 is for a first manual installation with a packaged selector.
PRIMARY=0
primary_requested; primary_status=$?
case "$primary_status" in
 0) PRIMARY=1;;
 2) die "$(msg PRIMARY_INCOMPLETE)";;
esac
SELECTOR_SOURCE=""
if [ "$PRIMARY" = 1 ]; then
  SELECTOR_SOURCE="$HERE/Library/Extensions/NVPrimarySelector.kext"
  [ -d "$SELECTOR_SOURCE" ] || SELECTOR_SOURCE="$EXT/NVPrimarySelector.kext"
  [ -d "$SELECTOR_SOURCE" ] && [ ! -L "$SELECTOR_SOURCE" ] || die "$(msg PRIMARY_NEEDS_SELECTOR)"
  codesign --verify --strict "$SELECTOR_SOURCE" || die "$(msg PRIMARY_SIGNATURE_INVALID)"
  KEXTS="$KEXTS NVPrimarySelector"
fi
# The video codecs (vendor/nvenc) are one library beside the plugin. A package built without it would install and then
# silently leave Ada without a hardware encoder and Safari on the wrong decoder, so the install stops before it changes anything.
[ -f "$HERE/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/libnvencvt.dylib" ] || \
  die "$(msg NO_NVENCVT)"
# A plugin built without NVMTL_RELEASE reads request files in /tmp and writes frame dumps there. Refuse it before anything changes.
PLUGBIN="$HERE/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver"
{ [ -f "$PLUGBIN" ] && LC_ALL=C grep -aq 'NVMTL_FLAVOR=release' "$PLUGBIN" && ! LC_ALL=C grep -aq 'NVMTL_FLAVOR=dev' "$PLUGBIN"; } || \
  die "$(msg NOT_RELEASE_PLUGIN)"
# kmutil builds the auxiliary collection from every kext in /Library/Extensions, so one that names a dependency this
# macOS lacks stops the build for all of them. 2.5.3 report: a Realtek USB Wi-Fi kext (RtWlanU1827) needed
# com.apple.iokit.IOUSBFamily, which macOS 15 no longer has, and the stop said only "test kernel collection build
# failed". This names that kext, where it is, and what to do; it is not one of ours, so it is never moved or changed here.
kmutil_blocker() {  # <kmutil log> <extensions folder>: prints a sentence for the user, or nothing
  local log=$1 ext=$2 line id dep path x
  line=$(grep -m1 -oE "Unable to resolve dependencies: '[^']+' names a dependency on '[^']+'" "$log" 2>/dev/null) || return 0
  id=$(printf '%s' "$line" | sed -E "s/^Unable to resolve dependencies: '([^']+)'.*/\1/")
  dep=$(printf '%s' "$line" | sed -E "s/.*names a dependency on '([^']+)'$/\1/")
  case "$id" in com.nullmoth.*|org.hackintosh.experimental.NVPrimarySelector) return 0;; esac
  path=""
  for x in "$ext"/*.kext; do
    [ -f "$x/Contents/Info.plist" ] || continue
    [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$x/Contents/Info.plist" 2>/dev/null)" = "$id" ] && { path=$x; break; }
  done
  msg KMUTIL_BLOCKER "$id" "$dep" "${path:-$(msg KMUTIL_BLOCKER_UNKNOWN)}" "$ext"
}
# Shared with uninstall.sh: resolve old staging references by bundle identity,
# never by filename. Existing permanent paths may contain a pending update;
# recovery of a missing/temporary path requires the recorded version too.
permanent_kext_path() {
  local wanted_id=$1 wanted_version=$2 recorded=$3 candidate resolved found="" id version
  if [ -d "$recorded" ]; then
    resolved=$(cd "$recorded" && pwd -P) || return 1
    case "$resolved" in /private/var/tmp/*|/var/tmp/*|/private/tmp/*|/tmp/*) ;;
      *)
        id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$resolved/Contents/Info.plist" 2>/dev/null) || id=''
        if [ "$id" = "$wanted_id" ]; then printf '%s\n' "$resolved"; return 0; fi
        ;;
    esac
  fi
  for candidate in "$EXT"/*.kext /Library/Apple/System/Library/Extensions/*.kext; do
    [ -d "$candidate" ] && [ ! -L "$candidate" ] || continue
    id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$candidate/Contents/Info.plist" 2>/dev/null) || continue
    [ "$id" = "$wanted_id" ] || continue
    version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$candidate/Contents/Info.plist" 2>/dev/null) || continue
    [ -n "$wanted_version" ] && [ "$version" = "$wanted_version" ] || continue
    resolved=$(cd "$candidate" && pwd -P) || return 1
    if [ -n "$found" ] && [ "$found" != "$resolved" ]; then
      msg AMBIGUOUS_KEXT "$wanted_id" "$wanted_version" >&2; echo >&2; return 1
    fi
    found=$resolved
  done
  [ -n "$found" ] || { msg NO_INSTALLED_MATCH "$wanted_id" "$wanted_version" "$recorded" >&2; echo >&2; return 1; }
  printf '%s\n' "$found"
}

step "$(msg STEP_TEST_KC)"
T=$(mktemp -d /var/tmp/nullmoth.XXXX) && [ -n "$T" ] && mkdir -p "$T/repo" || die "$(msg PREFLIGHT_DIR_FAILED)"
# Preserve extensions outside /Library/Extensions, including Apple add-ons
# such as RemoteVirtualInterface and third-party kexts such as MacPorts macFUSE.
# Use their permanent paths, not disposable preflight/staging copies.
EXTERNAL_KEXT_ARGS=(); EXTERNAL_KEXT_IDS=""
if [ -s "$KC" ]; then
  kmutil inspect -a x86_64 -A "$KC" --show-extension-info > "$T/existing-kexts" 2>/dev/null \
    || die "$(msg INSPECT_EXISTING_FAILED)"
  while IFS=$'\t' read -r external_id external_version external_path external_rest; do
    case "$external_path" in *.kext) ;; *) continue;; esac
    case "$external_path" in "$EXT"/*|/System/*) continue;; esac
    printf '%s' "$external_id" | grep -Eq '^[A-Za-z0-9_.-]+$' || die "$(msg EXTERNAL_ID_INVALID)"
    if [ "$AMD_PANEL_TOUCHED" = 1 ] && [ "$external_id" = com.nullmoth.NMGopFB ]; then continue; fi
    case "$external_id" in com.nullmoth.NVRM|com.nullmoth.NVAccel|com.nullmoth.NVRMFB|com.nullmoth.NVRMAGDC|com.nullmoth.NMIntelFB) continue;; esac
    permanent_path=$(permanent_kext_path "$external_id" "$external_version" "$external_path") \
      || die "$(msg EXTERNAL_PRESERVE_FAILED "$external_id")"
    parent=$permanent_path
    while :; do
      require_install_directory "$parent"
      [ "$parent" != / ] || break
      parent=$(dirname "$parent")
    done
    EXTERNAL_KEXT_ARGS+=(-p "$permanent_path")
    EXTERNAL_KEXT_IDS="$EXTERNAL_KEXT_IDS $external_id"
  done < "$T/existing-kexts"
fi
for x in "$EXT"/*.kext; do [ -d "$x" ] || continue; n=$(basename "$x" .kext); case " $KEXTS $REMOVED_KEXTS " in *" $n "*) ;; *) cp -R "$x" "$T/repo/" || die "$(msg STAGE_THIRD_PARTY "$n")";; esac; done
for k in $KEXTS; do cp -R "$(kpath $k)" "$T/repo/" || die "$(msg COPY_ITEM "$k")"; done
if [ "$PRIMARY" = 1 ]; then
  primary_apply "$T/repo/NVRM.kext" NVRM && primary_apply "$T/repo/NVAccel.kext" NVAccel \
    || die "$(msg PRIMARY_PREPARE_FAILED)"
fi
# macOS 26 kmutil silently skips kexts not owned by root ("No binaries or codeless kexts were provided").
chown -R root:wheel "$T/repo" && chmod -R go-w "$T/repo" || die "$(msg PREFLIGHT_PERMS)"
kmutil create -n aux --volume-root / ${KARG[@]+"${KARG[@]}"} -B $KB -S $KS --repository "$T/repo" ${EXTERNAL_KEXT_ARGS[@]+"${EXTERNAL_KEXT_ARGS[@]}"} -A "$T/aux.kc" -z >"$T/kmutil.log" 2>&1 || { tail -20 "$T/kmutil.log"; why=$(kmutil_blocker "$T/kmutil.log" "$EXT"); [ -z "$why" ] || die "$(msg TEST_KC_FAILED_WHY "$why")"; die "$(msg TEST_KC_FAILED)"; }
[ -s "$T/aux.kc" ] || die "$(msg TEST_KC_NO_OUTPUT)"
INS=$(kmutil inspect -a x86_64 -A "$T/aux.kc" 2>/dev/null) || die "$(msg TEST_KC_INSPECT_FAILED)"
for k in $KEXTS; do printf '%s\n' "$INS" | grep -oE '(com\.nullmoth\.[A-Za-z0-9]+|org\.hackintosh\.experimental\.NVPrimarySelector)' | grep -Fxq "$(primary_bundle_id "$k")" || { tail -20 "$T/kmutil.log"; die "$(msg KMUTIL_REFUSED "$k")"; }; done
for k in $REMOVED_KEXTS; do
  if printf '%s\n' "$INS" | grep -oE 'com\.nullmoth\.[A-Za-z0-9]+' | grep -Fxq "$(primary_bundle_id "$k")"; then
    die "$(msg TEST_KC_RETAINED "$k")"
  fi
done
for external_id in $EXTERNAL_KEXT_IDS; do
  printf '%s\n' "$INS" | awk '{print $1}' | grep -Fxq "$external_id" || die "$(msg TEST_KC_DROPPED "$external_id")"
done
ok "$(msg OK_TEST_KC)"
[ "${CHECK:-0}" = 1 ] && { rm -rf "$T"; echo; echo "CHECK PASS (nothing changed)"; exit 0; }

SIPS=$(csrutil status 2>/dev/null)
if printf '%s\n' "$SIPS" | grep -q 'status: enabled\.' || printf '%s\n' "$SIPS" | grep -q 'Filesystem Protections: enabled'; then
  rm -rf "$T"
  die "$(msg SIP_PROTECTING)"
fi

BK=$(mktemp -d "/Library/NullMoth/backup-$(date +%Y%m%d-%H%M%S).XXXXXX") && [ -n "$BK" ] && [ -d "$BK" ] || die "$(msg BACKUP_DIR_FAILED)"
[ "${CHECK:-0}" = 1 ] || printf 'bk=%s\n' "$BK" >> "$LOCKDIR/owner" || die "$(msg GUARD_BACKUP_UNRECORDED)"
step "$(msg STEP_BACKUP "$BK")"
printf '%s\n' "$BUILD" > "$BK/macos-build" || die "$(msg RECORD_BUILD_FAILED)"
[ "$PRIMARY" != 1 ] || touch "$BK/primary-selector-used" || die "$(msg RECORD_PRIMARY_FAILED)"
[ "$INTEL_PANEL_TOUCHED" != 1 ] || touch "$BK/intel-panel-touched" || die "$(msg RECORD_INTEL_ROLLBACK)"
[ "$AMD_PANEL_TOUCHED" != 1 ] || touch "$BK/amd-panel-touched" || die "$(msg RECORD_AMD_ROLLBACK)"
if [ "$AUDIO_TOUCHED" = 1 ]; then
  touch "$BK/audio-touched" || die "$(msg RECORD_AUDIO_ROLLBACK)"
  [ ! -f "$AUDIO_MARKER" ] || backup_copy "audio opt-in" cp -p "$AUDIO_MARKER" "$BK/nvidia-audio.sha256"
fi
CHANGED_KEXTS="$KEXTS${REMOVED_KEXTS:+ $REMOVED_KEXTS}"
# ditto, not cp -Rp: cp re-applies file flags through symlinks and stopped on nvmtl/libvulkan.dylib with "chflags: Too
# many levels of symbolic links" (Mac 1.10 logs 10-10, 2 uploads); ditto keeps links, flags and xattrs, as the restore does.
for k in $KEXTS $REMOVED_KEXTS; do [ ! -e "$EXT/$k.kext" ] || backup_copy "$k" ditto "$EXT/$k.kext" "$BK/$k.kext"; done
for b in NVMTLDriver.bundle NVIDIAShared.bundle nvmtl NVKZinkGLDriver.bundle nvmtl-allow.txt; do [ ! -e "$GB/$b" ] || backup_copy "$b" ditto "$GB/$b" "$BK/$b"; done
[ ! -f "$KC" ] || backup_copy "kernel collection" cp -p "$KC" "$BK/AuxiliaryKernelExtensions.kc"
[ ! -d /Library/NullMoth/kexts ] || backup_copy "cached accelerators" ditto /Library/NullMoth/kexts "$BK/kexts"
[ ! -f /Library/NullMoth/os-major ] || backup_copy "OS record" cp -p /Library/NullMoth/os-major "$BK/os-major"
[ ! -f /Library/NullMoth/driver-version ] || backup_copy "version record" cp -p /Library/NullMoth/driver-version "$BK/driver-version"
# Back up the firmware from wherever it actually is. This version reads it from $FW, but a release
# before the move kept it in $FWOLD, so on an upgrade $FW does not exist yet and backing up only $FW
# saved nothing. Both restore paths (rollback_install and the boot-guard fallback) are gated on
# $BK/nvfw, so an empty backup made them no-ops: the fallback put the previous driver back with NO
# firmware at all and the Mac came up with no display and no way out. Measured on the test Mac.
if [ -d "$FW" ]; then backup_copy firmware ditto "$FW" "$BK/nvfw"
# The old location is backed up only if root owns it and no one else can write it: a folder another account planted in
# /Users/Shared would otherwise become the backup, and a rollback would copy that account's files into $FW, which the
# kernel reads.
elif [ -d "$FWOLD" ] && [ ! -L "$FWOLD" ] && [ "$(stat -f '%u %Lp' "$FWOLD" | awk '{g=substr($2,length($2)-1,1); o=substr($2,length($2),1); print ($1==0 && g !~ /[2367]/ && o !~ /[2367]/) ? "ours" : "not"}')" = ours ]; then backup_copy firmware ditto "$FWOLD" "$BK/nvfw"
fi
ok "$(msg OK_BACKUP)"

step "$(msg STEP_INSTALL)"
INSTALLING=1; [ "${CHECK:-0}" = 1 ] || : > "$LOCKDIR/installing"
for k in $REMOVED_KEXTS; do rm -rf "$EXT/$k.kext" || die "$(msg REMOVE_RESTORE "$k" "$BK")"; done
for k in $KEXTS; do
  source=$(kpath "$k")
  if [ "$PRIMARY" = 1 ]; then source="$T/repo/$k.kext"; fi
  rm -rf "$EXT/$k.kext" && ditto "$source" "$EXT/$k.kext" || die "$(msg COPY_RESTORE "$k" "$BK")"
done
# both NVAccel builds stay on disk, so the first start after a macOS upgrade can switch to the matching one
mkdir -p /Library/NullMoth && rm -rf /Library/NullMoth/kexts && ditto "$HERE/Library/NullMoth/kexts" /Library/NullMoth/kexts || die "$(msg COPY_ACCEL_RESTORE "$BK")"
for target in 15 26; do
  dir=/Library/NullMoth/kexts/$target
  if [ "$PRIMARY" = 1 ]; then
    primary_apply "$dir/NVAccel.kext" NVAccel || die "$(msg PRIMARY_CACHE_RESTORE "$target" "$BK")"
  fi
  [ -f "$dir/NVAccel.kext/Contents/MacOS/NVAccel" ] && [ -f "$dir/NVAccel.kext/Contents/Info.plist" ] || die "$(msg MISSING_ACCEL_RESTORE "$target" "$BK")"
  (cd "$dir" && find NVAccel.kext -type f -exec shasum -a 256 '{}' \;) > "$dir/SHA256SUMS" || die "$(msg CACHE_MANIFEST_FAILED "$target")"
done
chown -R root:wheel /Library/NullMoth/kexts && chmod -R go-w /Library/NullMoth/kexts || die "$(msg CACHE_PERMS_FAILED)"
echo "$MAJ" > /Library/NullMoth/os-major || die "$(msg RECORD_OS_FAILED)"
mkdir -p "$GB" || die "$(msg CREATE_BUNDLE_DIR_FAILED)"
# The card runs these images and the kernel reads them, so this directory must be ours. It used to live in
# /Users/Shared, which is world-writable (1777): a directory left there by anyone else was adopted as-is,
# because the only permission step was a chmod that adds read bits and never takes write away. Refuse
# anything we did not make, the way the shader caches already refuse a cache someone else could have written.
if [ -e "$FW" ] && [ -n "$(find "$FW" -maxdepth 0 \( ! -user root -o -perm -o+w -o -perm -g+w \) -print -quit 2>/dev/null)" ]; then
  rm -rf "$FW" || die "$(msg CLEAR_FW_DIR_FAILED)"
  echo "   note: $(msg NOTE_FW_REPLACED)"
fi
mkdir -p "$FW" || die "$(msg CREATE_FW_DIR_FAILED)"
# $GB/nvmtl is replaced wholesale below, so move the shared shader caches aside first. NVMTLLibraryLoad.m
# reads them from NVMTL_AIRCACHE_DIR (/Library/GPUBundles/nvmtl/aircache) and uses that path whenever it is
# writable, which is what lets every process - WindowServer included - share one persistent cache instead of
# compiling into a private one that a reboot or a temp sweep throws away.
CACHEKEPT=""
for c in aircache spvcache; do
  [ ! -d "$GB/nvmtl/$c" ] || { mv "$GB/nvmtl/$c" "$T/keep-$c" && CACHEKEPT="$CACHEKEPT $c" || die "$(msg STASH_FAILED "$GB/nvmtl/$c")"; }
done
# A user's own settings survive updates: the lines between these two markers in nvrm610.conf are put back after the
# copy below. An RTX 3050 (GA106, GH #130) ran only with NVMTL_NO_SURFACE_PAGEOFF=1 and uncached command pools, and every
# update wrote the file fresh and dropped them. Only driver knobs (NVMTL_/NVK_/NVRM_ with plain values) are kept.
MYCONF_START='# --- my settings, kept on update ---'; MYCONF_END='# --- end my settings ---'
[ ! -f "$GB/nvmtl/nvrm610.conf" ] || sed -n "/^$MYCONF_START\$/,/^$MYCONF_END\$/p" "$GB/nvmtl/nvrm610.conf" \
  | grep -E -e "^($MYCONF_START|$MYCONF_END|(NVMTL|NVK|NVRM)_[A-Z0-9_]+=[A-Za-z0-9.,_-]{0,64})\$" \
      -e '^NVMTL_SANDBOX_NVDEC=[[:blank:]A-Za-z0-9.,_-]{0,64}$' > "$T/my-conf" || : > "$T/my-conf"
for b in NVMTLDriver.bundle nvmtl ${GLD_BUNDLE:+"$GLD_BUNDLE"}; do rm -rf "$GB/$b" && ditto "$HERE/Library/GPUBundles/$b" "$GB/$b" || die "$(msg COPY_RESTORE "$b" "$BK")"; done
# Packages up to 3.0.5-nvk installed NVIDIAShared.bundle, which held NVIDIA's closed compiler libraries. This package
# does not carry it (the plugin used it only with the NVMTL_VENDOR_COMPILER developer switch); the backup above keeps the
# old copy for rollback, and an update removes it.
rm -rf "$GB/NVIDIAShared.bundle" || die "$(msg REMOVE_SHARED_RESTORE "$BK")"
[ -n "$GLD_BUNDLE" ] || rm -rf "$GB/NVKZinkGLDriver.bundle" || die "$(msg REMOVE_GL_RESTORE "$BK")"
if [ -s "$T/my-conf" ] && [ -f "$GB/nvmtl/nvrm610.conf" ]; then
  cat "$T/my-conf" >> "$GB/nvmtl/nvrm610.conf" || die "$(msg KEEP_SETTINGS_RESTORE "$BK")"
  ok "$(msg OK_KEPT_SETTINGS "$(grep -cvE '^#' "$T/my-conf")")"
fi
# nvmtl was just replaced wholesale: when the separate AMD/Intel driver is installed, its Vulkan drivers (which its
# own installer put in /Library/NullMoth/gpu-userland) go back in beside NVK
if [ -d "$EXT/NMXGPU.kext" ] && [ -d /Library/NullMoth/gpu-userland ]; then
  ditto /Library/NullMoth/gpu-userland "$GB/nvmtl" || die "$(msg COPY_GPU_USERLAND_RESTORE "$BK")"
fi
cp "$HERE/Library/GPUBundles/nvmtl-allow.txt" "$GB/" || die "$(msg COPY_ALLOW_LIST_FAILED)"
ditto "$HERE/Users/Shared/nvfw" "$FW" || die "$(msg COPY_FIRMWARE_FAILED)"
chown -R root:wheel "$FW" && chmod -R go-w,a+rX "$FW" || die "$(msg FW_PERMS_FAILED)"
# nothing reads the old location any more; leaving it behind leaves a writable folder with our name on it
rm -rf "$FWOLD" 2>/dev/null || true
for k in $KEXTS; do chown -R root:wheel "$EXT/$k.kext" && chmod -R 755 "$EXT/$k.kext" || die "$(msg KEXT_PERMS_FAILED "$k")"; done
# An update replaces kexts the user already allowed. macOS keeps that approval per bundle (kext_policy; these kexts have
# no team) and the code hash of the copy it last loaded from each path (kext_load_history_v3). For a kext the user
# already allowed at this path, record the new hash, so the record matches what the next start loads. A kext never
# allowed is left to macOS. The database is SIP-protected; the driver's SIP setting (0x0A43) allows root to write it.
# Measured on an update (Core Ultra 5 225F, macOS 26): while this script replaces the loaded kexts macOS shows a
# "kext upgrade" notice, but the first restart loads the new kexts from the collection built below (kernelmanagerd:
# every one "approved", 0 filtered), so an update needs one restart. ALLOWED counts the kexts macOS already allows.
KPDB=/var/db/SystemPolicyConfiguration/KextPolicy; ALLOWED=0
if [ -f "$KPDB" ] && [ -x /usr/bin/sqlite3 ]; then
  for k in $KEXTS; do
    id=$(primary_bundle_id "$k"); p="$EXT/$k.kext"
    printf '%s' "$id" | grep -Eq '^[A-Za-z0-9.]+$' || continue
    [ "$(/usr/bin/sqlite3 "$KPDB" "select allowed from kext_policy where ifnull(team_id,'')='' and bundle_id='$id'" 2>/dev/null)" = 1 ] || continue
    ALLOWED=$((ALLOWED + 1))
    # only NVRM is signed in the package; macOS records the unsigned ones' hashes itself
    ch=$(codesign -dvvv "$p" 2>&1 | awk -F= '/^CDHash=/{print $2; exit}')
    printf '%s' "$ch" | grep -Eq '^[0-9a-f]{40}$' || continue
    /usr/bin/sqlite3 "$KPDB" "update kext_load_history_v3 set cdhash='$ch' where path='$p' and bundle_id='$id' and ifnull(team_id,'')=''" 2>/dev/null \
      || echo "   note: $(msg NOTE_APPROVAL_READONLY "$k")"
  done
fi
chown -R root:wheel ${GLD_BUNDLE:+"$GB/$GLD_BUNDLE"} "$GB/NVMTLDriver.bundle" "$GB/nvmtl" "$GB/nvmtl-allow.txt" || die "$(msg BUNDLE_PERMS_FAILED)"
# WindowServer runs as _windowserver and must read the bundles and the allow list. WAS: cp under the app's privileged
# helper (umask 077) left nvmtl-allow.txt at 0600, WindowServer got no Metal device, and CoreDisplay aborted
# ("Failed to create MetalDevice") on every start: the crash loop after install on many machines.
chmod -R go-w,a+rX ${GLD_BUNDLE:+"$GB/$GLD_BUNDLE"} "$GB/NVMTLDriver.bundle" "$GB/nvmtl" && chmod 644 "$GB/nvmtl-allow.txt" || die "$(msg BUNDLE_PERMS_FAILED)"
sudo -u _windowserver /bin/test -r "$GB/nvmtl-allow.txt" || die "$(msg WS_CANNOT_READ "$GB/nvmtl-allow.txt" "$BK")"
# Create the shared shader caches the plugin looks for. Without them NVMTL_AIRCACHE_DIR never resolves, so
# WindowServer, which compiles the compositor's pipelines on demand, re-translates them from scratch at every start
# and its content renders black until the translation finishes (community patch #19; ownership below).
# NOTE: this must stay AFTER the "chmod -R go-w ... $GB/nvmtl" above. That recursive chmod would otherwise
# strip the write bits back off aircache/spvcache and the shared cache would silently stop working.
mkdir -p "$GB/nvmtl/aircache" "$GB/nvmtl/spvcache" || die "$(msg CREATE_CACHES_FAILED)"
# Owned by WindowServer (_windowserver), writable by nobody else: WindowServer loads what is in these caches as
# compiled shaders, so a cache any user can write (1777, as first proposed) would let a local user plant code into
# WindowServer. Other processes see the folders read-only and keep their own private caches, which the plugin already
# does when NVMTL_AIRCACHE_DIR is not writable. A cache kept from an earlier install is reused only if nobody but
# _windowserver could have written into it; otherwise it starts empty.
for c in $CACHEKEPT; do
  [ -d "$T/keep-$c" ] || continue
  if [ -z "$(find "$T/keep-$c" \( ! -user _windowserver -o -perm -o+w -o -perm -g+w \) -print -quit 2>/dev/null)" ]; then
    rm -rf "$GB/nvmtl/$c" && mv "$T/keep-$c" "$GB/nvmtl/$c" || die "$(msg RESTORE_CACHE_FAILED "$GB/nvmtl/$c")"
  else rm -rf "$T/keep-$c"; echo "   note: $(msg NOTE_CACHE_WRITABLE "$c")"; fi
done
chown -R _windowserver:wheel "$GB/nvmtl/aircache" "$GB/nvmtl/spvcache" || die "$(msg CACHE_OWNER_FAILED)"
chmod 0755 "$GB/nvmtl/aircache" "$GB/nvmtl/spvcache" || die "$(msg CACHE_PERMS_FAILED2)"
if [ -n "$GLD_BUNDLE" ]; then
  "$GB/nvmtl/zink/gld_bundle_probe" NVKZinkGLDriver || die "$(msg GLD_NOT_TRUSTED "$BK")"
fi
NEWKC="$KC.nullmoth-install-new"; rm -f "$NEWKC"
kmutil create -n aux --volume-root / ${KARG[@]+"${KARG[@]}"} -B $KB -S $KS --repository "$EXT" ${EXTERNAL_KEXT_ARGS[@]+"${EXTERNAL_KEXT_ARGS[@]}"} -A "$NEWKC" -z >"$T/kmutil2.log" 2>&1 || die "$(msg LIVE_KC_FAILED "$BK")"
[ -s "$NEWKC" ] || die "$(msg LIVE_KC_NO_OUTPUT "$BK")"
INS=$(kmutil inspect -a x86_64 -A "$NEWKC" 2>/dev/null) || die "$(msg LIVE_KC_INSPECT_FAILED "$BK")"
for k in $KEXTS; do printf '%s\n' "$INS" | grep -oE '(com\.nullmoth\.[A-Za-z0-9]+|org\.hackintosh\.experimental\.NVPrimarySelector)' | grep -Fxq "$(primary_bundle_id "$k")" || die "$(msg NEW_KC_MISSING "$k" "$BK")"; done
for k in $REMOVED_KEXTS; do
  if printf '%s\n' "$INS" | grep -oE 'com\.nullmoth\.[A-Za-z0-9]+' | grep -Fxq "$(primary_bundle_id "$k")"; then
    die "$(msg NEW_KC_RETAINED "$k" "$BK")"
  fi
done
for external_id in $EXTERNAL_KEXT_IDS; do
  printf '%s\n' "$INS" | awk '{print $1}' | grep -Fxq "$external_id" || die "$(msg NEW_KC_DROPPED "$external_id" "$BK")"
done
mv -f "$NEWKC" "$KC" || die "$(msg PUBLISH_KC_FAILED "$BK")"
INSTALLING=0
rm -rf "$T"
ok "$(msg OK_INSTALLED)"
# Record the version for the app's update check. Only the app's setup wrote it, so installs from the release tar left it
# empty and the app kept offering the version already installed (10-10 chat, 1.10.0).
# the licences and notices of everything this package carries, beside the driver they cover
if [ -d "$HERE/licenses" ]; then rm -rf /Library/NullMoth/licenses && ditto "$HERE/licenses" /Library/NullMoth/licenses \
  && chmod -R go-w /Library/NullMoth/licenses || echo "   note: $(msg NOTE_LICENCES_FAILED)"; fi
# /Library/NullMoth must stay traversable by every user: ARM apps' nm-arm lives under it and runs as the user. A root
# shell with umask 077 (the Mac app's privileged steps) left it 700 in 2.7, which hid nm-arm from its own user.
mkdir -p /Library/NullMoth && chmod 755 /Library/NullMoth || echo "   note: $(msg NOTE_NULLMOTH_UNREADABLE)"
if [ -f "$HERE/VERSION" ]; then mkdir -p /Library/NullMoth && tr -cd '0-9.\n' < "$HERE/VERSION" | head -n 1 > /Library/NullMoth/driver-version.tmp \
  && chmod 644 /Library/NullMoth/driver-version.tmp && mv /Library/NullMoth/driver-version.tmp /Library/NullMoth/driver-version; fi

step "$(msg STEP_BOOT_ARGS)"
# A remove flag left by a boot-picker removal that did not finish keeps every NullMoth kext off at boot. Installing
# again means the driver is wanted, so the flag goes; the boot picker sets it again when it is chosen.
nvram -d 7C436110-AB2A-4BBB-A880-FE41995C9F82:nullmoth-remove 2>/dev/null || true

step "$(msg STEP_FALLBACK)"
# The kernel's boot guard (nvrm_off.h) turns the driver off after two starts in a row that never brought the display
# up, so the Mac reaches a desktop on the firmware's framebuffer. This one-shot job then puts the previous driver back
# from this install's backup and restarts once. It removes itself as soon as the new driver has shown its display
# (nullmoth-nv-ok), so nothing keeps running on a Mac where the update worked. A fresh install has no previous driver to
# go back to: the guard still keeps the Mac usable, and nothing is restored.
nvram -d 7C436110-AB2A-4BBB-A880-FE41995C9F82:nullmoth-nv-starts 2>/dev/null || true
nvram -d 7C436110-AB2A-4BBB-A880-FE41995C9F82:nullmoth-nv-ok 2>/dev/null || true
LG=/Library/NullMoth/lastgood.sh; LGP=/Library/LaunchDaemons/com.nullmoth.lastgood.plist
launchctl bootout system/com.nullmoth.lastgood 2>/dev/null || true
rm -f "$LG" "$LGP"
if [ -d "$BK/NVRM.kext" ]; then
  mkdir -p /Library/NullMoth /Library/LaunchDaemons || die "$(msg FALLBACK_FOLDERS_FAILED)"
  cat > "$LG.tmp" <<EOF || die "$(msg FALLBACK_WRITE_FAILED)"
#!/bin/bash
# Written by the NVIDIA driver install: restores the driver in $BK if the installed one cannot start.
PATH=/usr/bin:/bin:/usr/sbin:/sbin
BK='$BK'; LOG=/Library/NullMoth/lastgood.log; V=7C436110-AB2A-4BBB-A880-FE41995C9F82
# no launchctl bootout here: booting out the running job kills this script before it can restart the Mac (10-17 test)
done_job() { rm -f /Library/LaunchDaemons/com.nullmoth.lastgood.plist /Library/NullMoth/lastgood.sh; }
if nvram \$V:nullmoth-nv-ok >/dev/null 2>&1; then echo "\$(date) the new driver brought its display up; keeping it" >> \$LOG; done_job; exit 0; fi
v=\$(nvram \$V:nullmoth-nv-starts 2>/dev/null | cut -f2)
case "\$v" in %0[2-9a-f]|%[1-9a-f]?) ;; *) exit 0;; esac
[ -d "\$BK/NVRM.kext" ] || { echo "\$(date) the driver turned itself off but its backup \$BK is gone" >> \$LOG; done_job; exit 0; }
echo "\$(date) the new driver did not bring the display up twice; restoring the previous driver from \$BK" >> \$LOG
for k in $CHANGED_KEXTS; do rm -rf "$EXT/\$k.kext"; [ ! -e "\$BK/\$k.kext" ] || ditto "\$BK/\$k.kext" "$EXT/\$k.kext"; done
for b in NVMTLDriver.bundle NVIDIAShared.bundle nvmtl NVKZinkGLDriver.bundle nvmtl-allow.txt; do rm -rf "$GB/\$b"; [ ! -e "\$BK/\$b" ] || ditto "\$BK/\$b" "$GB/\$b"; done
rm -rf /Library/NullMoth/kexts "$FW"
[ ! -d "\$BK/kexts" ] || ditto "\$BK/kexts" /Library/NullMoth/kexts
[ ! -d "\$BK/nvfw" ] || ditto "\$BK/nvfw" "$FW"
# the previous driver may be one that reads the old location
[ ! -d "\$BK/nvfw" ] || ! mkdir -m 0755 "$FWOLD" 2>/dev/null || ditto "\$BK/nvfw" "$FWOLD"
if [ -f "\$BK/AuxiliaryKernelExtensions.kc" ]; then cp -p "\$BK/AuxiliaryKernelExtensions.kc" "$KC"; else rm -f "$KC"; fi
[ ! -f "\$BK/os-major" ] || cp -p "\$BK/os-major" /Library/NullMoth/os-major
if [ -f "\$BK/driver-version" ]; then cp -p "\$BK/driver-version" /Library/NullMoth/driver-version; else rm -f /Library/NullMoth/driver-version; fi
if [ -f "\$BK/audio-touched" ]; then
  rm -f "$AUDIO_MARKER"
  [ ! -f "\$BK/nvidia-audio.sha256" ] || cp -p "\$BK/nvidia-audio.sha256" "$AUDIO_MARKER"
fi
nvram -d \$V:nullmoth-nv-starts 2>/dev/null
echo "previous" > /Library/NullMoth/driver-restored
done_job
echo "\$(date) previous driver restored; restarting" >> \$LOG
shutdown -r now
EOF
  chmod 755 "$LG.tmp" && chown root:wheel "$LG.tmp" && mv -f "$LG.tmp" "$LG" || die "$(msg FALLBACK_INSTALL_FAILED)"
  cat > "$LGP" <<EOF || die "$(msg FALLBACK_PLIST_FAILED)"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Label</key><string>com.nullmoth.lastgood</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>$LG</string></array>
<key>RunAtLoad</key><true/></dict></plist>
EOF
  chmod 644 "$LGP" && chown root:wheel "$LGP" || die "$(msg FALLBACK_PERMS_FAILED)"
  ok "$(msg OK_FALLBACK "$BK")"
else
  ok "$(msg OK_NO_FALLBACK)"
fi
step "$(msg STEP_BOOTGUARD)"
# The kernel's guard only counts a start as good when the framebuffer lights a head, or when the card reports that none
# of its connectors has a display. A laptop whose panel hangs off the integrated GPU reaches that report late and does
# not always reach it: two boots that missed it switched a healthy driver off, leaving the Mac with no NVIDIA card in
# Metal at all. A desktop that comes up and stays up is also a good start, so this job says so. A boot that never
# reaches a desktop keeps its count, which is what the guard is for.
BG=/Library/NullMoth/bootguard.sh; BGP=/Library/LaunchDaemons/com.nullmoth.bootguard.plist
launchctl bootout system/com.nullmoth.bootguard 2>/dev/null || true
mkdir -p /Library/NullMoth /Library/LaunchDaemons || die "$(msg BOOTGUARD_FOLDERS_FAILED)"
cat > "$BG.tmp" <<'EOF' || die "$(msg BOOTGUARD_WRITE_FAILED)"
#!/bin/bash
# Written by the NVIDIA driver install: the desktop came up, so this start counts as good.
PATH=/usr/bin:/bin:/usr/sbin:/sbin
V=7C436110-AB2A-4BBB-A880-FE41995C9F82; LOG=/Library/NullMoth/bootguard.log
n=0
while [ "$n" -lt 48 ]; do
  if pgrep -x WindowServer >/dev/null 2>&1; then
    sleep 45
    pgrep -x WindowServer >/dev/null 2>&1 || { n=$((n + 1)); continue; }
    nvram -d $V:nullmoth-nv-starts 2>/dev/null
    nvram $V:nullmoth-nv-ok=1 2>/dev/null
    echo "$(date) the desktop came up and stayed up; this start counts as good" >> $LOG
    exit 0
  fi
  n=$((n + 1)); sleep 5
done
echo "$(date) no desktop within four minutes; the start keeps its count" >> $LOG
EOF
chmod 755 "$BG.tmp" && chown root:wheel "$BG.tmp" && mv -f "$BG.tmp" "$BG" || die "$(msg BOOTGUARD_INSTALL_FAILED)"
cat > "$BGP" <<EOF || die "$(msg BOOTGUARD_PLIST_FAILED)"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Label</key><string>com.nullmoth.bootguard</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>$BG</string></array>
<key>RunAtLoad</key><true/></dict></plist>
EOF
chmod 644 "$BGP" && chown root:wheel "$BGP" || die "$(msg BOOTGUARD_PERMS_FAILED)"
ok "$(msg OK_BOOTGUARD)"
# A missing boot-args variable is empty only after a successful NVRAM listing.
# A failed read must never become an empty value that we later overwrite.
read_boot_args() {
  local listing
  listing=$(nvram -p 2>/dev/null) || return 1
  printf '%s\n' "$listing" | sed -n $'s/^boot-args\t//p'
}
ba=$(read_boot_args) || ba=""
for a in nvfb=1 nvaccel=1; do case " $ba " in *" $a "*) ;; *) echo "   NOTE: $(msg NOTE_BOOTARG_MISSING "$a")";; esac; done
# WindowServer is a platform binary: with AMFI enforcing it refuses the Metal plugin ("mapping process is a platform
# binary, but mapped file is not"), reaches the desktop with no Metal device and asserts "Failed to create MetalDevice".
# Two reports had boot-args with nvfb/nvaccel but neither AMFI argument.
amfi_note() {
  case " $1 " in *" amfi_get_out_of_my_way="*|*" amfi="*) ;;
    *) echo "   NOTE: $(msg NOTE_AMFI)";;
  esac
}
amfi_note "$ba"
# WhateverGreen's boot screen copy (on unless gfxrst=4) reads a console mapping macOS may already have freed when this
# driver's display first opens, and the Mac panics in IOFramebuffer::postOpen.
# A note alone left machines unprotected, so the installer also adds gfxrst=4 to the NVRAM boot-args when no gfxrst is
# set (a gfxrst the user chose stays). OpenCore configs that write their own boot-args at every start replace the NVRAM
# value, so the note about config.plist stays; uninstall.sh removes only a gfxrst=4 recorded here as added.
weg_gfxrst() {   # $1 = current boot-args; prints the boot-args to write, or nothing when no change is due
  case " $1 " in *" gfxrst="*) return 0;; esac
  if [ -n "$1" ]; then echo "$1 gfxrst=4"; else echo "gfxrst=4"; fi
}
weg_gfxrst_apply() {
  local nb record temporary meta owner mode current
  current=$(read_boot_args) || return 1
  [ "$current" = "$1" ] || return 1
  nb=$(weg_gfxrst "$1"); [ -n "$nb" ] || return 0
  record=/Library/NullMoth/added-boot-args
  [ -d /Library/NullMoth ] && [ ! -L /Library/NullMoth ] || return 1
  meta=$(stat -f '%u %Lp' /Library/NullMoth) || return 1
  owner=${meta%% *}; mode=${meta#* }
  [ "$owner" = 0 ] || return 1
  case "$mode" in *[2367]?|*[2367]) return 1;; esac
  if [ -e "$record" ] || [ -L "$record" ]; then
    [ -f "$record" ] && [ ! -L "$record" ] && grep -qx 'gfxrst=4' "$record" || return 1
  fi
  temporary=$(mktemp /Library/NullMoth/.added-boot-args.XXXXXX) || return 1
  if ! (printf '%s\n' 'gfxrst=4' > "$temporary" && chmod 600 "$temporary" && chown root:wheel "$temporary"); then
    rm -f "$temporary"; return 1
  fi
  if ! nvram boot-args="$nb" 2>/dev/null; then rm -f "$temporary"; return 1; fi
  if ! mv -f "$temporary" "$record"; then
    # Do not replace another process's later boot-args while recovering a failed record write.
    if current=$(read_boot_args) && [ "$current" = "$nb" ]; then
      if [ -n "$1" ]; then nvram boot-args="$1"; else nvram -d boot-args; fi
    fi
    rm -f "$temporary"; return 1
  fi
  echo "   $(msg WEG_GFXRST_ADDED)"
}
if kmutil showloaded --list-only --bundle-identifier as.vit9696.WhateverGreen 2>/dev/null | grep -q WhateverGreen; then
  nb=$(weg_gfxrst "$ba")
  if [ -n "$nb" ]; then
    weg_gfxrst_apply "$ba" || echo "   NOTE: $(msg NOTE_GFXRST_FAILED)"
    echo "   NOTE: $(msg NOTE_GFXRST_CONFIG)"
  fi
fi

# Commit ownership only after all install/link/job steps succeeded. Rollback and
# the boot fallback restore this record together with the matching binary.
if [ "$AUDIO_TOUCHED" = 1 ]; then
  if [ "$AUDIO" = 1 ]; then
    audio_sum=$(shasum -a 256 "$EXT/NMXAudio.kext/Contents/MacOS/NMXAudio") || die "$(msg HASH_AUDIO_FAILED)"
    audio_sum=${audio_sum%% *}
    printf '%s' "$audio_sum" | grep -Eq '^[0-9a-f]{64}$' || die "$(msg AUDIO_HASH_INVALID)"
    (umask 077; printf '%s\n' "$audio_sum" > "$AUDIO_MARKER.tmp") \
      && chown root:wheel "$AUDIO_MARKER.tmp" && chmod 600 "$AUDIO_MARKER.tmp" && mv -f "$AUDIO_MARKER.tmp" "$AUDIO_MARKER" \
      || die "$(msg RECORD_AUDIO_OPTIN_FAILED)"
  else rm -f "$AUDIO_MARKER" || die "$(msg REMOVE_AUDIO_OPTIN_FAILED)"; fi
fi

# Native MetalFX DLSS is independent of the Wine/NVK provider.
choose_native_dlss() {
  printf '\n%s\n' '----------------------------------------------------------------------'
  echo "   $(msg DLSS_BANNER_TITLE)"
  printf '%s\n\n' '----------------------------------------------------------------------'
  echo "   $(msg DLSS_BANNER_1)"
  echo "   $(msg DLSS_BANNER_2)"
  echo "   $(msg DLSS_BANNER_3)"
  if [ "$DLSS_CHOICE" = ask ]; then
    if [ -t 0 ]; then
      printf '   %s' "$(msg DLSS_PROMPT)"
      answer=''; IFS= read -r answer || answer=''
      case "$answer" in y|Y|yes|YES) DLSS_CHOICE=yes;; *) DLSS_CHOICE=no;; esac
    else
      DLSS_CHOICE=no
    fi
  fi
  [ "$DLSS_CHOICE" = yes ] || [ "$DLSS_CHOICE" = wine ]
}

# Optional DLSS 4 / 4.5 files: downloaded from NVIDIA on this Mac and checked against pinned hashes. A failure here
# never undoes the driver install.
# dlss_fetch.sh runs as root from the private copy; it is only trusted when SHA256SUMS covered it and its tools.
dlss_step_covered() {
  local entry
  # The fork's packager writes ./relative paths; upstream also uses bare paths.
  # Match the complete checksum record so another filename cannot cover a tool.
  for entry in 'dlss_fetch\.sh' 'dlss/dlss_cache' 'dlss/nm_unzstd' 'dlss/assertfail_trap\.ptx'; do
    grep -qE "^[0-9a-fA-F]{64} [ *](\./)?${entry}$" "$HERE/SHA256SUMS" || return 1
  done
}
if [ -f "$HERE/dlss_fetch.sh" ] && ! dlss_step_covered; then
  echo "   NOTE: $(msg NOTE_DLSS_NOT_COVERED)"
elif [ -f "$HERE/dlss_fetch.sh" ]; then
  if choose_native_dlss; then
    step "$(msg STEP_DLSS)"
    dlss_args=(--yes)
    if [ "$DLSS_CHOICE" = wine ]; then dlss_args+=(--wine); fi
    /bin/bash "$HERE/dlss_fetch.sh" "${dlss_args[@]}" || echo "   NOTE: $(msg NOTE_DLSS_FAILED "$DLSS_CHOICE")"
  else
    echo "   $(msg DLSS_SKIPPED)"
  fi
fi


if [ "${NULLMOTH_GPU_BOOST:-}" = 1 ]; then
  boost=Optional/GPU-Boost
  if [ -f "$HERE/$boost/boost_daemon.sh" ] && [ -f "$HERE/$boost/nvmtl-boost" ]; then
    step "$(msg STEP_GPU_BOOST)"
    /bin/bash "$HERE/$boost/boost_daemon.sh" install "$HERE" ||
      echo "   NOTE: $(msg NOTE_BOOST_FAILED)"
  fi
fi

LOCAL_AI_DONE=0
ai_step_covered() {
  grep -qE '^[0-9a-fA-F]{64} [ *](\./)?ai_install\.sh$' "$HERE/SHA256SUMS"
}
if [ -f "$HERE/ai_install.sh" ] && ! ai_step_covered; then
  echo "   NOTE: $(msg NOTE_AI_NOT_COVERED)"
elif [ -f "$HERE/ai_install.sh" ]; then
  LOCAL_AI_STAGED=0
  LOCAL_AI_DIR_PRESENT=0
  if [ ! -L /Library/NullMoth ] && [ -d /Library/NullMoth ] && [ ! -L /Library/NullMoth/ai ] && [ -d /Library/NullMoth/ai ]; then
    LOCAL_AI_DIR_PRESENT=1
    if [ -f /Library/NullMoth/ai/enabled ] && [ ! -L /Library/NullMoth/ai/enabled ]; then
      LOCAL_AI_STAGED=1
    fi
  fi
  if [ "$LOCAL_AI_CHOICE" = ask ] && [ "$LOCAL_AI_STAGED" = 1 ]; then
    LOCAL_AI_CHOICE=yes
  elif [ "$LOCAL_AI_CHOICE" = ask ]; then
    if [ -t 0 ]; then
      printf '\n%s\n' '----------------------------------------------------------------------'
      printf '   %s' "$(msg AI_PROMPT)"
      answer=''; IFS= read -r answer || answer=''
      case "$answer" in y|Y|yes|YES|Yes) LOCAL_AI_CHOICE=yes;; *) LOCAL_AI_CHOICE=skip;; esac
    else
      LOCAL_AI_CHOICE=skip
    fi
  fi
  if [ "$LOCAL_AI_CHOICE" = yes ]; then
    step "$(msg STEP_AI)"
    if /bin/bash "$HERE/ai_install.sh" --stage; then
      LOCAL_AI_DONE=1
      echo "   $(msg AI_STAGED)"
    else
      echo "   NOTE: $(msg NOTE_AI_NOT_STAGED)"
    fi
  elif [ "$LOCAL_AI_CHOICE" = no ]; then
    if [ "$LOCAL_AI_STAGED" = 1 ] || [ "$LOCAL_AI_DIR_PRESENT" = 1 ]; then
      step "$(msg STEP_AI_REMOVE)"
      /bin/bash "$HERE/ai_install.sh" --remove || echo "   NOTE: $(msg NOTE_AI_REMOVE_FAILED)"
    fi
  fi
fi

# Optional WebKit helper lives in OpenCore, never the system kext repositories.
# This runs after the driver transaction. EFI failures retain the working driver.
webkit_manual() {
  echo "   $(msg WEBKIT_MANUAL_TITLE)"
  echo "   $(msg WEBKIT_KEXT "$SOURCE_PACKAGE/Optional/NVWebKitFixup/NVWebKitFixup.kext")"
  echo "   $(msg WEBKIT_MANUAL_1)"
  echo "   $(msg WEBKIT_MANUAL_2)"
  echo "   Arch=x86_64; ExecutablePath=Contents/MacOS/NVWebKitFixup; PlistPath=Contents/Info.plist"
  echo "   $(msg WEBKIT_MANUAL_3)"
  echo "   $(msg WEBKIT_TEMPLATE "$SOURCE_PACKAGE/Optional/NVWebKitFixup/Kernel-Add.plist")"
  echo "   $(msg WEBKIT_GUIDE "$SOURCE_PACKAGE/Optional/NVWebKitFixup/README.md")"
}
choose_webkit_fixup() {
  printf '\n%s\n' '----------------------------------------------------------------------'
  echo "   $(msg WEBKIT_BANNER_1)"
  echo "   $(msg WEBKIT_BANNER_2)"
  printf '%s\n\n' '----------------------------------------------------------------------'
  echo "   $(msg WEBKIT_BANNER_3)"
  echo "   $(msg WEBKIT_BANNER_4)"
  if [ "$WEBKIT_CHOICE" = ask ]; then
    WEBKIT_CHOICE=manual
    if [ -t 0 ]; then
      printf '   %s' "$(msg WEBKIT_PROMPT)"
      answer=''; IFS= read -r answer || answer=''
      case "$answer" in a|A|auto|automatic) WEBKIT_CHOICE=auto;; s|S|skip) WEBKIT_CHOICE=skip;; esac
    fi
  fi
}
webkit_step_covered() {
  local entry
  for entry in 'efi\.py' 'Kernel-Add\.plist' 'NVWebKitFixup\.kext/Contents/Info\.plist' \
               'NVWebKitFixup\.kext/Contents/MacOS/NVWebKitFixup' 'NVWebKitFixup\.kext/Contents/_CodeSignature/CodeResources'; do
    grep -qE "^[0-9a-fA-F]{64} [ *](\./)?Optional/NVWebKitFixup/${entry}$" "$HERE/SHA256SUMS" || return 1
  done
}
if [ -d "$HERE/Optional/NVWebKitFixup/NVWebKitFixup.kext" ]; then
  choose_webkit_fixup
  case "$WEBKIT_CHOICE" in
    manual) webkit_manual;;
    auto)
      if ! webkit_step_covered; then
        echo "   NOTE: $(msg NOTE_WEBKIT_NOT_COVERED)"
        webkit_manual
      else
        webkit_args=(install)
        [ -z "$EFI_TARGET" ] || webkit_args+=(--target "$EFI_TARGET")
        if ! /usr/bin/python3 "$HERE/Optional/NVWebKitFixup/efi.py" "${webkit_args[@]}"; then
          echo "   NOTE: $(msg NOTE_WEBKIT_FAILED)"
          webkit_manual
        fi
      fi;;
    skip) echo "   $(msg WEBKIT_SKIPPED)";;
  esac
fi

echo; say DONE_REBOOT
if [ "$ALLOWED" = "$(echo $KEXTS | wc -w | tr -d ' ')" ]; then
  say UPDATE_ONE_RESTART_1
  say UPDATE_ONE_RESTART_2
else
  say ALLOW_IN_SETTINGS
fi
if [ "$LOCAL_AI_DONE" = 1 ]; then
  say AI_AFTER_RESTART
fi
say UNDO "$BK"
