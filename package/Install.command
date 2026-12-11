#!/bin/bash
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
LANG_ARGS=()
case "${NULLMOTH_LANG:-}" in
  en|zh|vi) LANG_ARGS=("--lang=$NULLMOTH_LANG");;
esac
if [ "$(id -u)" -eq 0 ]; then
  exec /bin/bash "$HERE/install.sh" --payload "$HERE" ${LANG_ARGS[@]+"${LANG_ARGS[@]}"} "$@"
fi
exec /usr/bin/sudo /bin/bash "$HERE/install.sh" --payload "$HERE" ${LANG_ARGS[@]+"${LANG_ARGS[@]}"} "$@"
