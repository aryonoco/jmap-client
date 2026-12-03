#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri
#
# The binary gates over a library that scripts/build_library.sh built.
#
#   scripts/binary_gates.sh <gate> <outdir> <libname>
#
# Gates: shared-exports, soname, dt-needed, archive-exports.
#
# Each gate fails closed. set -e stops at the first failing command,
# pipefail makes an nm or readelf failure fail its pipeline, and test -s
# stops an empty symbol list from comparing equal to an empty allowlist.
# Every check stands on its own line, because set -e ignores a failure
# on the left of &&. No gate compares undefined symbols: those differ
# between aarch64 and x86-64 (outline atomics, __tls_get_addr).

set -euo pipefail

usage() {
  echo "usage: $0 <shared-exports|soname|dt-needed|archive-exports> <outdir> <libname>" >&2
  exit 2
}

[[ $# -eq 3 ]] || usage
gate=$1
outdir=$2
libname=$3

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
abi=$(sed -n 's/^version = "\([0-9][0-9]*\)\.\([0-9][0-9]*\)\.[0-9][0-9]*"$/\1.\2/p' \
  "$repo/jmap_client.nimble")
test -n "$abi"
node="JMAP_$abi"
so="$outdir/lib$libname.so.$abi"
archive="$outdir/lib$libname.a"
allowlist="$outdir/allowlist.txt"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

shared_exports() {
  test -s "$allowlist"
  nm -D --defined-only "$so" | awk '{print $NF}' | sort -u >"$work/so.txt"
  test -s "$work/so.txt"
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
  test -n "$arch"
  expected="$repo/tests/wire_contract/dt-needed.txt"
  awk -v arch="$arch" '$1 == arch {for (i = 2; i <= NF; i++) print $i}' \
    "$expected" | sort -u >"$work/want.txt"
  if ! test -s "$work/want.txt"; then
    echo "dt-needed: $expected has no line for $arch" >&2
    exit 1
  fi
  readelf -d "$so" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | sort -u >"$work/needed.txt"
  test -s "$work/needed.txt"
  if ! diff "$work/want.txt" "$work/needed.txt" >/dev/null; then
    echo "dt-needed: $so on $arch needs: $(paste -sd ' ' "$work/needed.txt")" >&2
    echo "  expected ($expected): $(paste -sd ' ' "$work/want.txt")" >&2
    exit 1
  fi
  echo "dt-needed: $arch $(paste -sd ' ' "$work/needed.txt")"
}

archive_exports() {
  test -s "$allowlist"
  nm -g --defined-only "$archive" | awk 'NF==3 {print $3}' | sort -u >"$work/exports.txt"
  test -s "$work/exports.txt"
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

case "$gate" in
shared-exports) shared_exports ;;
soname) soname ;;
dt-needed) dt_needed ;;
archive-exports) archive_exports ;;
*) usage ;;
esac
