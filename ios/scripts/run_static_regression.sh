#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
python3 verify_localizations.py --strict-complete "$@"
for check in verify_*.py; do
  [[ "$check" == verify_localizations.py ]] && continue
  python3 "$check"
done
python3 test_package_full_music.py
python3 test_localization_contract.py
python3 test_store_screenshots.py
