#!/usr/bin/env bash
#
# Exercises bin/translate and the translate-shell backend against a fake
# `trans`, so it runs offline and without translate-shell installed.

set -uo pipefail

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
stub=$(mktemp -d)
trap 'rm -rf -- "$stub"' EXIT

cat >"$stub/trans" <<'STUB'
#!/usr/bin/env bash
input=$(cat)
for arg in "$@"; do [[ $arg == -identify ]] && { echo "${STUB_DETECT-de}"; exit 0; }; done
case ${STUB_MODE:-ok} in
  ok)      printf '[%s] %s\n' "${@: -1}" "$input" ;;
  empty)   exit 0 ;;
  refused) echo "Connection refused" >&2; exit 1 ;;
  broken)  echo "[ERROR] Oops, something broke." >&2; exit 2 ;;
esac
STUB
chmod +x "$stub/trans"

pass=0 fail=0
check() { # name expected actual
  if [[ $2 == "$3" ]]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); printf 'FAIL %s\n  expected: %q\n  actual:   %q\n' "$1" "$2" "$3"
  fi
}
run() { PATH="$stub:$PATH" "$root/bin/translate" "$@"; }

check "translates and reports the detected language" $'OK de\n[:fr] Guten Tag' "$(run auto fr 'Guten Tag')"
check "text that looks like an option is translated, not parsed" $'OK de\n[:en] -h --help' "$(run auto en '-h --help')"
check "markup-shaped text passes through untouched" $'OK de\n[:en] <img src=x>' "$(run auto en '<img src=x>')"
check "multi-line text stays whole" $'OK de\n[:en] one\ntwo' "$(run auto en $'one\ntwo')"
check "an unrecognised detection becomes -" $'OK -\n[:en] hi' "$(STUB_DETECT='Deutsch!' run auto en hi)"
check "blank text needs no backend" "OK -" "$(run auto fr '   ')"
check "a refused connection is offline" "ERR offline" "$(STUB_MODE=refused run auto fr hi | head -n 1)"
check "a backend error is failed, with its message" $'ERR failed\n[ERROR] Oops, something broke.' "$(STUB_MODE=broken run auto fr hi)"
check "an empty translation is failed" "ERR failed" "$(STUB_MODE=empty run auto fr hi | head -n 1)"
check "an invalid target is refused" "ERR failed" "$(run auto 'fr;rm' hi | head -n 1)"
check "a given source is passed to trans and reported back" $'OK en\n[en:fr] hello' "$(run en fr hello)"
check "an invalid source is refused" "ERR failed" "$(run 'x;y' fr hi | head -n 1)"
check "the old <target> <text> form still works, detecting the source" $'OK de\n[:fr] Guten Tag' "$(run fr 'Guten Tag')"
check "an unknown backend is missing" "ERR missing" "$(OMARCHY_TRANSLATOR_BACKEND=nope run auto fr hi | head -n 1)"
check "a backend name cannot walk out of bin/backends" "ERR failed" "$(OMARCHY_TRANSLATOR_BACKEND=../x run auto fr hi | head -n 1)"

echo "backend: $pass passed, $fail failed"
(( fail == 0 ))
