#!/bin/bash
ssh() { shift; /bin/bash -c "$*"; }
scp() {
  local paths=() arg
  for arg in "$@"; do [ "$arg" = -q ] || paths+=("${arg#local:}"); done
  cp "${paths[@]}"
}
rsync() {
  local paths=() arg
  for arg in "$@"; do paths+=("${arg#local:}"); done
  command rsync "${paths[@]}"
}
