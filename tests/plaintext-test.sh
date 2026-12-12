#!/usr/bin/env bash
#
# Every text sink in the plugin's QML must be plain text: translations,
# clipboard contents and backend messages are untrusted, and an AutoText
# sink would render markup like <img src=...> and load it.

set -uo pipefail
root=$(cd -- "$(dirname -- "$0")/.." && pwd)
fail=0

for file in "$root"/*.qml; do
  # Each Text / TextEdit / TextArea block opening, and whether a textFormat
  # line follows within it before the next element opens.
  awk -v file="$(basename "$file")" '
    /^[[:space:]]*(component [A-Za-z]+: )?(Text|TextEdit|QQC\.TextArea)[[:space:]]*\{/ { open = NR; next }
    open && /textFormat:[[:space:]]*(Text|TextEdit)\.PlainText/ { open = 0; next }
    open && /^[[:space:]]*[A-Z][A-Za-z.]*[[:space:]]*\{/ { printf "%s:%d: text element without textFormat PlainText\n", file, open; bad = 1; open = 0 }
    END { exit bad }
  ' "$file" || fail=1
done

if (( fail )); then echo "plaintext: FAILED"; exit 1; fi
echo "plaintext: every text sink is PlainText"
