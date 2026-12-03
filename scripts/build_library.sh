#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri
#
# The one build pipeline for every library flavour.
#
#   JMC_NIM_FLAGS='...' scripts/build_library.sh <debug|release> <root.nim> \
#     <libname> <outdir> [extra-allowlist]
#
# Writes lib<libname>.a, lib<libname>.so.<MAJOR>.<MINOR>, the development
# symlink lib<libname>.so, allowlist.txt and nimcache/ into <outdir>.
#
# Nim's --app:lib output exports its whole runtime (NimMain, its hooks,
# every global the codegen did not mark static), so two Nim libraries in
# one process collide with each other. Here Nim builds a static archive,
# the archive is prelinked into one relocatable object, and every symbol
# in that object except the header's functions is made local. The
# archive and the shared library are both made from that one object, so
# they cannot differ in what they export. The shared library must come
# from the localised object: its version script's jmap_* glob alone
# would also export any internal name that happens to start with jmap_.
#
# The allowlist is never committed: it is the header's function list,
# derived through the parser the header gates use, so the header
# snapshot is what locks it.

set -euo pipefail

usage() {
  echo "usage: JMC_NIM_FLAGS=... $0 <debug|release> <root.nim> <libname> <outdir> [extra-allowlist]" >&2
  exit 2
}

[[ $# -eq 4 || $# -eq 5 ]] || usage
flavour=$1
root=$2
libname=$3
outdir=$4
extra=${5:-}

case "$flavour" in
debug) release_flags=() ;;
release) release_flags=(-d:release --stackTrace:off) ;;
*) usage ;;
esac

: "${JMC_NIM_FLAGS:?JMC_NIM_FLAGS must hold the Nim library flags (set by the justfile)}"
read -ra nim_flags <<<"$JMC_NIM_FLAGS"
cc=${CC:-gcc}
ld=${LD:-ld}
objcopy=${OBJCOPY:-objcopy}
ar=${AR:-ar}

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
abi=$(sed -n 's/^version = "\([0-9][0-9]*\)\.\([0-9][0-9]*\)\.[0-9][0-9]*"$/\1.\2/p' \
  "$repo/jmap_client.nimble")
if ! test -n "$abi"; then
  echo "$0: no MAJOR.MINOR version in $repo/jmap_client.nimble" >&2
  exit 1
fi
soname="lib$libname.so.$abi"

mkdir -p "$outdir"
outdir=$(cd "$outdir" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# 1. The allowlist: one exported name per line.
nim r --hints:off --warnings:off "$repo/scripts/render_c_header.nim" \
  --function-names >"$outdir/allowlist.txt"
if [[ -n "$extra" ]]; then
  cat "$extra" >>"$outdir/allowlist.txt"
fi
if ! test -s "$outdir/allowlist.txt"; then
  echo "$0: the allowlist is empty ($outdir/allowlist.txt)" >&2
  exit 1
fi

# 2. Nim builds a plain static archive.
nim c "${nim_flags[@]}" "${release_flags[@]}" --nimcache:"$outdir/nimcache" \
  -o:"$work/raw.a" "$root"

# 3. One relocatable object holding every member.
"$ld" -r --whole-archive "$work/raw.a" -o "$work/prelinked.o"

# 4. Everything but the allowlist becomes local.
"$objcopy" --keep-global-symbols="$outdir/allowlist.txt" \
  "$work/prelinked.o" "$work/local.o"

# 5. The static archive. ar appends to an existing archive, so a stale
# member would survive without the rm.
rm -f "$outdir/lib$libname.a"
"$ar" rcs "$outdir/lib$libname.a" "$work/local.o"

# 6. The shared library, from the same object.
printf 'JMAP_%s { global: jmap_*; local: *; };\n' "$abi" >"$work/version.map"
"$cc" -shared "$work/local.o" -Wl,--version-script="$work/version.map" \
  -Wl,-soname,"$soname" -Wl,--no-undefined -Wl,--as-needed \
  -o "$outdir/$soname"
ln -sfn "$soname" "$outdir/lib$libname.so"

echo "Built: $outdir/lib$libname.a, $outdir/$soname ($flavour)"
