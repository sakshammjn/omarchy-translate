#!/usr/bin/env bash
#
# Exercises bin/prefill against a fake wl-paste, so it never reads (or
# touches) the real selection and clipboard.

set -uo pipefail

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
stub=$(mktemp -d)
trap 'rm -rf -- "$stub"' EXIT

# PRIMARY_TYPES / PRIMARY_TEXT and CLIP_TYPES / CLIP_TEXT describe the two
# selections; a selection with no types is empty.
cat >"$stub/wl-paste" <<'STUB'
#!/usr/bin/env bash
which=CLIP list=false
for arg in "$@"; do
  case $arg in --primary) which=PRIMARY ;; --list-types) list=true ;; esac
done
types_var=${which}_TYPES text_var=${which}_TEXT
[[ -n ${!types_var:-} ]] || { echo "Nothing is copied" >&2; exit 1; }
if [[ $list == true ]]; then printf '%b\n' "${!types_var}"; else printf '%s' "${!text_var:-}"; fi
STUB
chmod +x "$stub/wl-paste"

pass=0 fail=0
check() {
  if [[ $2 == "$3" ]]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); printf 'FAIL %s\n  expected: %q\n  actual:   %q\n' "$1" "$2" "$3"
  fi
}
run() { env PATH="$stub:$PATH" "$@" "$root/bin/prefill"; }

check "the selection wins over the clipboard" "selected" \
  "$(run PRIMARY_TYPES=text/plain PRIMARY_TEXT=selected CLIP_TYPES=text/plain CLIP_TEXT=copied)"
check "the clipboard is used when nothing is selected" "copied" \
  "$(run CLIP_TYPES=text/plain CLIP_TEXT=copied)"
check "a blank selection falls through to the clipboard" "copied" \
  "$(run PRIMARY_TYPES=text/plain PRIMARY_TEXT='   ' CLIP_TYPES=text/plain CLIP_TEXT=copied)"
check "an image on the clipboard is ignored" "" \
  "$(run CLIP_TYPES=image/png CLIP_TEXT=binary)"
check "a password manager's secret is never used" "" \
  "$(run CLIP_TYPES='text/plain\nx-kde-passwordManagerHint' CLIP_TEXT=hunter2)"
check "a secret selection falls through to a normal clipboard" "copied" \
  "$(run PRIMARY_TYPES='text/plain\nx-kde-passwordManagerHint' PRIMARY_TEXT=hunter2 CLIP_TYPES=text/plain CLIP_TEXT=copied)"
check "nothing anywhere prints nothing" "" "$(run)"

echo "prefill: $pass passed, $fail failed"
(( fail == 0 ))
