#!/bin/bash
set -euo pipefail

sdk_dir="${RK_SDK_DIR:-$(git -C "$(dirname "$(realpath "$0")")" rev-parse --show-toplevel)}"
output="${1:?Usage: git-build-info.sh OUTPUT_FILE}"

{
  git -C "$sdk_dir" log -1 --format='Commit: %H%nDate: %cI%nSubject: %s'
  printf 'Branch: %s\n' "$(git -C "$sdk_dir" symbolic-ref --short -q HEAD || printf detached)"
  printf '\nWorking tree status:\n'
  git -C "$sdk_dir" status --short
} > "$output"

