#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
"${CC:-cc}" -std=c11 -Wall -Wextra -Werror -pedantic -O2 Sources/GuestCore.c Sources/GuestJIT.c Tests/guest_core_test.c -o "$temp/guest-test"
"$temp/guest-test"
