#!/bin/bash
set -eu

if [[ $# != 1 || $(id -u) == 0 ]]; then
    echo "Run as the logged-in user: $0 DISPLAY-UUID | --remove" >&2
    exit 2
fi

label=com.geekaudio.display-brightness-sync
domain="gui/$(id -u)"
job="$domain/$label"
directory="$HOME/Library/Application Support/GeekAudio/DisplayBrightnessSync"
program="$directory/display-brightness-sync"
agents="$HOME/Library/LaunchAgents"
plist="$agents/$label.plist"

if [[ $1 == --remove ]]; then
    if launchctl print "$job" >/dev/null 2>&1; then launchctl bootout "$job"; fi
    rm -f "$plist" "$program"
    rmdir "$directory" 2>/dev/null || true
    exit 0
fi

source_dir="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$directory" "$agents"
work="$(mktemp -d "$directory/.install.XXXXXX")"
restore=0
previously_loaded=0

finish() {
    local status=$?
    trap - EXIT HUP INT TERM
    if [[ $restore == 1 ]]; then
        if [[ -f "$work/old-program" ]]; then mv -f "$work/old-program" "$program"; else rm -f "$program"; fi
        if [[ -f "$work/old.plist" ]]; then mv -f "$work/old.plist" "$plist"; else rm -f "$plist"; fi
        if [[ $previously_loaded == 1 && -f "$plist" ]]; then launchctl bootstrap "$domain" "$plist"; fi
    fi
    rm -rf "$work"
    exit "$status"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM

sdk="$(xcrun --show-sdk-path)"
xcrun clang -O2 -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Werror \
    -framework Foundation -framework ApplicationServices \
    -F"$sdk/System/Library/PrivateFrameworks" -framework DisplayServices \
    "$source_dir/main.m" -o "$work/program"
codesign --force --sign - --identifier "$label" "$work/program"
codesign --verify --strict "$work/program"
"$work/program" "$1" --check

candidate="$work/job.plist"
plutil -create xml1 "$candidate"
plutil -insert Label -string "$label" "$candidate"
plutil -insert ProgramArguments -array "$candidate"
plutil -insert ProgramArguments.0 -string "$program" "$candidate"
plutil -insert ProgramArguments.1 -string "$1" "$candidate"
plutil -insert LimitLoadToSessionType -string Aqua "$candidate"
plutil -insert RunAtLoad -bool YES "$candidate"
plutil -insert KeepAlive -dictionary "$candidate"
plutil -insert KeepAlive.SuccessfulExit -bool NO "$candidate"
plutil -insert ThrottleInterval -integer 5 "$candidate"
plutil -lint "$candidate"
chmod 755 "$work/program"
chmod 644 "$candidate"

if launchctl print "$job" >/dev/null 2>&1; then previously_loaded=1; fi
if [[ $previously_loaded == 1 ]] && cmp -s "$work/program" "$program" && cmp -s "$candidate" "$plist"; then
    exit 0
fi
if [[ -f "$program" ]]; then cp -p "$program" "$work/old-program"; fi
if [[ -f "$plist" ]]; then cp -p "$plist" "$work/old.plist"; fi
if [[ $previously_loaded == 1 ]]; then launchctl bootout "$job"; fi
restore=1
mv -f "$work/program" "$program"
mv -f "$candidate" "$plist"
launchctl bootstrap "$domain" "$plist"
restore=0
