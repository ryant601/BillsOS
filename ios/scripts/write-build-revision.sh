#!/bin/sh
set -eu

revision_file="${SCRIPT_OUTPUT_FILE_0:?Missing build revision output path}"
mkdir -p "$(dirname "$revision_file")"

revision=""
if revision=$(git -C "$SRCROOT" rev-parse --short=8 HEAD 2>/dev/null); then
    if ! git -C "$SRCROOT" diff --quiet HEAD -- .; then
        revision="$revision+local"
    fi
fi

printf '%s\n' "$revision" > "$revision_file"
