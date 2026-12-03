#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri
#
# The binary gates over a library that scripts/build_library.sh built.
#
#   scripts/binary_gates.sh <gate> <outdir> <libname>
#
# Gates: shared-exports, soname, dt-needed, archive-exports,
# alloc-escapes, foreign-free, no-call-depth.
#
# Each gate fails closed. set -e stops at the first failing command,
# pipefail makes an nm or readelf failure fail its pipeline, and test -s
# stops an empty symbol list from comparing equal to an empty allowlist.
# Every check stands on its own line, because set -e ignores a failure
# on the left of &&. No gate compares undefined symbols: those differ
# between aarch64 and x86-64 (outline atomics, __tls_get_addr).

set -euo pipefail

usage() {
  echo "usage: $0 <shared-exports|soname|dt-needed|archive-exports|alloc-escapes|foreign-free|no-call-depth> <outdir> <libname>" >&2
  exit 2
}

[[ $# -eq 3 ]] || usage
gate=$1
outdir=$2
libname=$3

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
abi=$(sed -n 's/^version = "\([0-9][0-9]*\)\.\([0-9][0-9]*\)\.[0-9][0-9]*"$/\1.\2/p' \
  "$repo/jmap_client.nimble")
if ! test -n "$abi"; then
  echo "$0: no MAJOR.MINOR version in $repo/jmap_client.nimble" >&2
  exit 1
fi
node="JMAP_$abi"
so="$outdir/lib$libname.so.$abi"
archive="$outdir/lib$libname.a"
allowlist="$outdir/allowlist.txt"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Fails unless $1 exists and is not empty; $2 says what was empty.
need_nonempty() {
  if ! test -s "$1"; then
    echo "$gate: $2 is empty or missing ($1)" >&2
    exit 1
  fi
}

shared_exports() {
  need_nonempty "$allowlist" "the allowlist"
  nm -D --defined-only "$so" | awk '{print $NF}' | sort -u >"$work/so.txt"
  need_nonempty "$work/so.txt" "nm's list of the shared library's exports"
  # GNU ld defines one absolute symbol named after the version node
  # itself; it is not an export, so it is expected by name.
  { sed "s/\$/@@$node/" "$allowlist"; echo "$node"; } | sort -u >"$work/want.txt"
  if ! diff "$work/want.txt" "$work/so.txt" >"$work/diff.txt"; then
    sed 's/@.*//' "$work/so.txt" | sort -u >"$work/so-names.txt"
    { cat "$allowlist"; echo "$node"; } | sort -u >"$work/want-names.txt"
    comm -13 "$work/want-names.txt" "$work/so-names.txt" >"$work/extra.txt"
    comm -23 "$work/want-names.txt" "$work/so-names.txt" >"$work/missing.txt"
    echo "shared-exports: $so does not export exactly the allowlist at $node" >&2
    echo "  $(wc -l <"$work/extra.txt") exported names not in the allowlist:" >&2
    sed 's/^/    /' "$work/extra.txt" >&2
    echo "  $(wc -l <"$work/missing.txt") expected names not exported:" >&2
    sed 's/^/    /' "$work/missing.txt" >&2
    echo "  full diff (want, have):" >&2
    sed 's/^/    /' "$work/diff.txt" >&2
    exit 1
  fi
  echo "shared-exports: $(wc -l <"$allowlist") names at $node"
}

soname() {
  local want="lib$libname.so.$abi"
  readelf -d "$so" | sed -n 's/.*(SONAME).*\[\(.*\)\]/\1/p' >"$work/soname.txt"
  if ! test -s "$work/soname.txt"; then
    echo "soname: $so has no SONAME; want $want" >&2
    exit 1
  fi
  if ! test "$(cat "$work/soname.txt")" = "$want"; then
    echo "soname: $so has SONAME $(cat "$work/soname.txt"); want $want" >&2
    exit 1
  fi
  echo "soname: $want"
}

dt_needed() {
  local arch expected
  arch=$(uname -m)
  if ! test -n "$arch"; then
    echo "dt-needed: uname -m printed nothing" >&2
    exit 1
  fi
  expected="$repo/tests/wire_contract/dt-needed.txt"
  awk -v arch="$arch" '$1 == arch {for (i = 2; i <= NF; i++) print $i}' \
    "$expected" | sort -u >"$work/want.txt"
  if ! test -s "$work/want.txt"; then
    echo "dt-needed: $expected has no line for $arch" >&2
    exit 1
  fi
  readelf -d "$so" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | sort -u >"$work/needed.txt"
  need_nonempty "$work/needed.txt" "readelf's DT_NEEDED list for $so"
  if ! diff "$work/want.txt" "$work/needed.txt" >/dev/null; then
    echo "dt-needed: $so on $arch needs: $(paste -sd ' ' "$work/needed.txt")" >&2
    echo "  expected ($expected): $(paste -sd ' ' "$work/want.txt")" >&2
    exit 1
  fi
  echo "dt-needed: $arch $(paste -sd ' ' "$work/needed.txt")"
}

archive_exports() {
  need_nonempty "$allowlist" "the allowlist"
  nm -g --defined-only "$archive" | awk 'NF==3 {print $3}' | sort -u >"$work/exports.txt"
  need_nonempty "$work/exports.txt" "nm's list of the archive's defined globals"
  sort -u "$allowlist" >"$work/want.txt"
  if ! diff "$work/want.txt" "$work/exports.txt" >"$work/diff.txt"; then
    echo "archive-exports: $archive does not define exactly the allowlist" >&2
    echo "  $(grep -c '^>' "$work/diff.txt" || true) defined globals not in the allowlist," \
      "$(grep -c '^<' "$work/diff.txt" || true) allowlist names not defined:" >&2
    sed 's/^/    /' "$work/diff.txt" >&2
    exit 1
  fi
  echo "archive-exports: $(wc -l <"$work/exports.txt") names"
}

# The objects Nim compiled for this library, one path per line.
objects() {
  find "$outdir/nimcache" -maxdepth 1 -name '*.o' | sort >"$work/objects.txt"
  need_nonempty "$work/objects.txt" "the list of objects under $outdir/nimcache"
}

# Writes to $work/hits.txt one "object: names" line for every object in
# $work/scan.txt that references any name in $1 (one per line).
undefined_hits() {
  local banned=$1 o
  : >"$work/hits.txt"
  while IFS= read -r o; do
    nm -u "$o" | awk '{print $NF}' | sort -u >"$work/undef.txt"
    grep -Fx -f "$banned" "$work/undef.txt" >"$work/hit.txt" || true
    if test -s "$work/hit.txt"; then
      echo "$(basename "$o"): $(paste -sd ' ' "$work/hit.txt")" >>"$work/hits.txt"
    fi
  done <"$work/scan.txt"
}

# Only the runtime file may call libc's allocator: everything else must
# reach it through the forced include's trampolines, or the host's hooks
# miss the allocation. A macro cannot rewrite a call that takes the
# function's address, which is what this catches.
alloc_escapes() {
  printf '%s\n' malloc calloc realloc free strdup strndup posix_memalign \
    aligned_alloc memalign valloc pvalloc reallocarray >"$work/banned.txt"
  objects
  grep -v '@sjmc_runtime\.c\.o$' "$work/objects.txt" >"$work/scan.txt" || true
  need_nonempty "$work/scan.txt" "the list of objects other than the runtime file's"
  # A control: the runtime file calls libc's free, so an nm that sees no
  # undefined names would fail here instead of passing every object.
  grep '@sjmc_runtime\.c\.o$' "$work/objects.txt" >"$work/runtime.txt" || true
  need_nonempty "$work/runtime.txt" "the runtime file's object"
  nm -u "$(cat "$work/runtime.txt")" | awk '{print $NF}' >"$work/runtime-undef.txt"
  if ! grep -qx free "$work/runtime-undef.txt"; then
    echo "alloc-escapes: nm does not show the runtime file's reference to free" >&2
    exit 1
  fi
  undefined_hits "$work/banned.txt"
  if test -s "$work/hits.txt"; then
    echo "alloc-escapes: objects other than the runtime file reference libc's allocator:" >&2
    sed 's/^/    /' "$work/hits.txt" >&2
    echo "  (a stale object from an earlier build? remove $outdir/nimcache and rebuild)" >&2
    exit 1
  fi
  echo "alloc-escapes: $(wc -l <"$work/scan.txt") objects, none references libc's allocator"
}

# A libc function that returns a malloc'ed buffer leaves Nim code to
# free it, and under the forced include that free goes to the host's
# free_fn, which never allocated it. A hit is fixed in the code.
foreign_free() {
  # _FORTIFY_SOURCE under optimisation renames the two printf producers
  # to their checking variants, so both spellings are the same producer.
  printf '%s\n' realpath getline getdelim getcwd asprintf vasprintf \
    __asprintf_chk __vasprintf_chk get_current_dir_name tempnam \
    >"$work/banned.txt"
  objects
  cp "$work/objects.txt" "$work/scan.txt"
  undefined_hits "$work/banned.txt"
  if test -s "$work/hits.txt"; then
    echo "foreign-free: objects reference libc functions that return malloc'ed buffers:" >&2
    sed 's/^/    /' "$work/hits.txt" >&2
    echo "  (a stale object from an earlier build? remove $outdir/nimcache and rebuild)" >&2
    exit 1
  fi
  echo "foreign-free: $(wc -l <"$work/scan.txt") objects, none references a producer"
}

# Nim's call-depth check writes a stack trace to stderr and calls
# exit(1) at a depth of 2,000, and no hook sees it. It lives in the
# system module's object, and --stackTrace:off leaves it out. An
# imported-symbol check cannot see it, because it shares exit and the
# stderr writes with paths the fatal hooks cut off, so its own
# definition is what is looked for.
no_call_depth() {
  local system="$outdir/nimcache/@psystem.nim.c.o"
  if ! test -f "$system"; then
    echo "no-call-depth: the system module's object is missing ($system)" >&2
    exit 1
  fi
  nm --defined-only "$system" | awk '{print $NF}' >"$work/defined.txt"
  need_nonempty "$work/defined.txt" "nm's list of symbols defined in $system"
  # grep's 1 is "no match"; anything above it is a failure of grep's own
  grep 'callDepthLimitReached' "$work/defined.txt" >"$work/hits.txt" || test $? -eq 1
  if test -s "$work/hits.txt"; then
    echo "no-call-depth: $system defines the call-depth check:" >&2
    sed 's/^/    /' "$work/hits.txt" >&2
    exit 1
  fi
  echo "no-call-depth: $(wc -l <"$work/defined.txt") symbols defined in the system object, no call-depth check"
}

case "$gate" in
shared-exports) shared_exports ;;
soname) soname ;;
dt-needed) dt_needed ;;
archive-exports) archive_exports ;;
alloc-escapes) alloc_escapes ;;
foreign-free) foreign_free ;;
no-call-depth) no_call_depth ;;
*) usage ;;
esac
