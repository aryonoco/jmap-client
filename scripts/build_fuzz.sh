#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri
#
# Builds the libFuzzer targets of fuzz/targets.nim into tmp/fuzz/bin/.
#
#   scripts/build_fuzz.sh          build every target
#   scripts/build_fuzz.sh --list   print the target names, one a line
#
# The Nim code is compiled once, as a static library whose objects carry
# libFuzzer's coverage counters and both sanitisers; the harness is then
# linked against it once per target. UBSan fails closed: a report is a
# crash, not a line on stderr. Nim's fatal hooks end in abort(), and
# -d:noSignalHandler leaves the signals to libFuzzer, as the shipped
# library leaves them to its host.
#
# The target list is read from the archive, not kept here: every fuzz_*
# function it defines, but the hook installer, is a target.

set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
out="$repo/tmp/fuzz"
lib="$out/libfuzz_targets.a"
clang="clang-19"
san=address,undefined
strict=-fno-sanitize-recover=undefined

# Nim's clang profile archives with a bare `llvm-ar`, a name it hard-codes;
# Debian and Ubuntu ship it only in llvm-19's own bin, beside the
# llvm-symbolizer that names the frames of a crash.
export PATH="/usr/lib/llvm-19/bin:$PATH"

targets() {
  nm --defined-only -g "$lib" | awk '$2 == "T" && $3 ~ /^fuzz_/ { print $3 }' |
    grep -vx fuzz_install_hooks | sort -u
}

if [[ ${1:-} == --list ]]; then
  test -f "$lib" || {
    echo "$0: $lib is not built" >&2
    exit 1
  }
  targets
  exit 0
fi
[[ $# -eq 0 ]] || {
  echo "usage: $0 [--list]" >&2
  exit 2
}

command -v "$clang" >/dev/null || {
  echo "$0: $clang is not installed (apt: clang-19 libclang-rt-19-dev llvm-19)" >&2
  exit 1
}

mkdir -p "$out/bin"
# ar appends to an existing archive, so a stale member would survive.
rm -f "$lib"
nim c --hints:off --cc:clang --clang.exe:"$clang" --clang.linkerexe:"$clang" \
  --app:staticlib --noMain --nimMainPrefix:fuzz -d:useMalloc -d:noSignalHandler \
  --passC:"-fsanitize=fuzzer-no-link,$san $strict -g -O1" \
  --nimcache:"$out/nimcache" -o:"$lib" "$repo/fuzz/targets.nim"

names=$(targets)
test -n "$names" || {
  echo "$0: $lib defines no fuzz_* target" >&2
  exit 1
}
for name in $names; do
  rm -f "$out/bin/$name"
  "$clang" -fsanitize=fuzzer,$san $strict -g -O1 -DFUZZ_ENTRY="$name" \
    "$repo/fuzz/harness.c" "$lib" -lm -lpthread -o "$out/bin/$name"
done
echo "Built $(wc -w <<<"$names") fuzz targets into $out/bin"
