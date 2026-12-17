#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
# Run every check and report each failure in the same job; a single failure
# still fails the gate. This avoids masking downstream regressions.
failed=()
run_check() {
  local name="$1"
  shift
  printf '\n== %s ==\n' "$name"
  if python3 "$name" "$@"; then
    return 0
  else
    failed+=("$name")
  fi
}
run_check verify_localizations.py --strict-complete "$@"
for check in verify_*.py; do
  [[ "$check" == verify_localizations.py ]] && continue
  run_check "$check"
done
run_check test_package_full_music.py
run_check test_localization_contract.py
if (( ${#failed[@]} > 0 )); then
  printf '\nStatic regression failures:\n'
  printf ' - %s\n' "${failed[@]}"
  exit 1
fi
printf '\nAll static regression checks passed.\n'
