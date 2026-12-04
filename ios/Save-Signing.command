#!/bin/bash
cd -- "$(dirname -- "$0")" || exit 1
/usr/bin/python3 scripts/save_signing.py "$@"
signing_result=$?
printf '\nPress Return to close this window.\n'
read -r _
exit "$signing_result"
