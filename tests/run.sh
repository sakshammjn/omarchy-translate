#!/usr/bin/env bash
# Runs every test; none needs a network, translate-shell, or a display.
set -uo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd)
status=0
node "$here/model-test.js" || status=1
"$here/backend-test.sh" || status=1
"$here/prefill-test.sh" || status=1
"$here/plaintext-test.sh" || status=1
exit $status
