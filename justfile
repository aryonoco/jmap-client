# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri
#
# =============================================================================
# jmap-client — Cross-platform JMAP client library
# Task runner
# =============================================================================

set shell := ["bash", "-euo", "pipefail", "-c"]

# =============================================================================
# DEFAULT & HELP
# =============================================================================

# Show available commands
default:
    @just --list

# Show version information for all tools
versions:
    @bash .devcontainer/scripts/doctor.sh --versions-only

# Check the dev environment: required tools fail, optional agents warn
doctor:
    @bash .devcontainer/scripts/doctor.sh

# =============================================================================
# SETUP
# =============================================================================

# Install project dependencies
setup:
    @# Older clones still point core.hooksPath at the deleted .githooks/;
    @# exit 5 ("not set") is the normal case and is ignored.
    -git config --unset core.hooksPath
    @echo "Installing project dependencies..."
    nimble refresh
    nimble install -d --accept
    nimble setup
    @# Versions come from mise.toml [env]; the guard turns a shell without
    @# mise's environment into a clear error instead of an unpinned install.
    @# The tools install from an empty directory: inside the checkout nimble
    @# also resolves jmap_client's requirements, and the forks pinned by URL
    @# and commit fail that solve.
    cd "$(mktemp -d)" && nimble install "nimalyzer@${NIMALYZER_VERSION:?run via mise (mise exec -- just setup)}" --accept
    cd "$(mktemp -d)" && nimble install "nph@${NPH_VERSION:?run via mise (mise exec -- just setup)}" --accept
    bash .devcontainer/scripts/setup-agents.sh
    @echo "Dependencies installed"

# Update all dependencies
update:
    nimble refresh
    nimble install -d --accept
    @echo "Dependencies updated"

# Generate nimble.lock for reproducible builds
lock:
    nimble lock
    @echo "nimble.lock generated"

# =============================================================================
# BUILDING
# =============================================================================

# Handle boxes crossing the C ABI may move between threads — a caller is
# free to hand one to another thread — so they live on Nim's shared heap
# rather than the default thread-local one. -d:useMalloc backs that
# shared heap with libc malloc/free, which also puts every Nim
# allocation in view of Valgrind, ASan and LeakSanitizer, not just the
# C side of the boundary.
#
# The library is built as a static archive and localised by
# scripts/build_library.sh; --app:lib would export the whole Nim runtime.
# -fPIC is needed even for the archive: without it a consumer's plugin
# that embeds the archive links cleanly and then fails to dlopen.
#
# The first call into the library starts its runtime, so nothing may
# rely on a host calling NimMain: --nimMainPrefix:jmc renames it out of
# the way of any other Nim library in the process, and -d:jmcRuntime
# compiles in the C runtime file that calls it once. That file includes
# the public header, hence the include path; it is absolute so that it
# does not depend on the directory the C compiler runs in.
#
# jmc_redirect.h is forced into every C file Nim compiles, so each
# malloc, calloc, realloc, free and strdup call reaches the host's
# allocator hooks through the runtime file's trampolines. It is passed
# as two space-free --passC values, because build_library.sh splits
# these flags on whitespace and Nim joins passC values with spaces.
#
# -d:noSignalHandler keeps Nim from installing handlers for six signals
# when the runtime starts: signal dispositions belong to the host, and a
# crash that is a signal must reach the host's own handlers.
#
# Every recipe that codegens the library reads these from here.
# lint-c-header-types compares Nim's emitted prototypes against the
# hand-written header, so it has to emit under the flags the shipped
# library is built with: a -d: added to one site and not the other would
# have it check a configuration nobody ships.
lib_flags := "--app:staticlib --noMain --nimMainPrefix:jmc -d:jmcRuntime -d:useMalloc -d:noSignalHandler -d:ssl --passC:-fPIC --passC:-I" + justfile_directory() + "/include --passC:-include --passC:" + justfile_directory() + "/src/jmap_client/internal/jmc_redirect.h"

# Build the debug library into bin/debug
build: (_build-lib "debug")

# Build the release library into bin/release
build-release: (_build-lib "release")

_build-lib flavour:
    JMC_NIM_FLAGS='{{ lib_flags }}' scripts/build_library.sh {{ flavour }} \
        src/jmap_client.nim jmap_client bin/{{ flavour }}

# Build the second, unrelated Nim library the link tests put beside jmap.
# It is built the way a third party would build one, with nothing
# localised: --app:lib for the shared form, and a plain static archive
# (-fPIC, so it can join a consumer's shared object) for the static form.
build-otherlib flavour="debug": (_build-lib flavour)
    #!/usr/bin/env bash
    set -euo pipefail
    case "{{ flavour }}" in
    debug) release=() ;;
    release) release=(-d:release) ;;
    *) echo "unknown flavour: {{ flavour }}" >&2; exit 2 ;;
    esac
    out="bin/{{ flavour }}/other"
    mkdir -p "$out"
    nim c --hints:off --app:lib "${release[@]}" --nimcache:"$out/nimcache-so" \
        -o:"$out/libother.so" ctests/support/otherlib.nim
    # ar appends to an existing archive, so a stale member would survive.
    rm -f "$out/libother.a"
    nim c --hints:off --app:staticlib --noMain --passC:-fPIC "${release[@]}" \
        --nimcache:"$out/nimcache-a" -o:"$out/libother.a" ctests/support/otherlib.nim
    echo "Built: $out/libother.so, $out/libother.a"

# The binary gates over one flavour: exactly the header's functions are
# exported from the shared library (at the version node) and defined in
# the archive, the SONAME, the declared dependencies, no object but the
# runtime file's calling libc's allocator, and no object calling a libc
# function that hands back a malloc'ed buffer for Nim to free. Release
# builds also have no call-depth check, whose limit writes to stderr and
# calls exit(1); debug builds keep it by decision, for their tracebacks.
lint-binary flavour="debug": (_build-lib flavour)
    #!/usr/bin/env bash
    set -euo pipefail
    gates=(shared-exports soname dt-needed archive-exports alloc-escapes foreign-free)
    if [ "{{ flavour }}" = release ]; then
        gates+=(no-call-depth)
    fi
    for gate in "${gates[@]}"; do
        scripts/binary_gates.sh "$gate" "bin/{{ flavour }}" jmap_client
    done

# H21 version agreement. The nimble version, the header's version
# macros, the string jmap_version() returns, the SONAME and the version
# node are five statements of one version.
lint-version: build
    @echo "Running H21 version agreement lint..."
    nim r --hints:off --warnings:off tests/lint/h21_version_agreement.nim bin/debug
    @echo "H21 version agreement lint passed"

# Build the C consumer bench against the shipped header and library.
# Building it is a spot check of the header: the bench is written from
# outside the library, against include/jmap_client.h alone, so a
# declaration the bench calls that no longer matches the library fails
# here. It calls about two thirds of the exported functions, so this
# does not replace lint-c-header-snapshot and lint-c-header-types,
# which gate the header as a whole. Running it needs a live JMAP server
# and stays manual, like the Nim bench.
build-c-bench: build
    gcc -std=c99 -Wall -Wextra -Werror -Iinclude \
        examples/jmap-c-cli/jmap_c_cli.c \
        -Lbin/debug -ljmap_client -Wl,-rpath,"$PWD/bin/debug" -o bin/debug/jmap-c-cli
    @echo "Built: bin/debug/jmap-c-cli"

# Compile and run every C compliance test against the built library.
# These are plain-C programs proving the ABI contract from the consumer
# side; they are NOT testament tests, which is why ctests/ sits outside
# tests/ (testament's `all` mode asserts on a category with no .nim
# files).
test-c flavour="debug": (_build-lib flavour)
    #!/usr/bin/env bash
    set -euo pipefail
    lib="bin/{{ flavour }}"
    mkdir -p "$lib/ctests"
    for f in ctests/t*.c; do
        out="$lib/ctests/$(basename "$f" .c)"
        # -D_POSIX_C_SOURCE opts back into strdup() and friends: plain
        # -std=c99 sets __STRICT_ANSI__, which suppresses glibc's
        # default-source feature macros and hides everything POSIX
        # adds on top of C99 — the canned-transport harness needs
        # strdup() to hand the library malloc'd response buffers.
        gcc -std=c99 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Werror \
            -fsanitize=address,undefined \
            -Iinclude "$f" \
            -L"$lib" -ljmap_client -Wl,-rpath,"$PWD/$lib" -o "$out"
        "$out"
    done
    echo "All C compliance tests passed"

# Link every ctests/links/l*.c test beside a second Nim library, four
# ways: against both shared libraries and against both archives, each in
# both link orders. A Nim runtime with global symbols fails one of these:
# at link time as multiple definitions, or at run time when one library's
# runtime interposes the other's.
#
# Then two things only an archive can show. Both archives go into a
# plug-in (ctests/links/plugin.c), a shared object a bare host dlopens
# privately; the plug-in is not sanitized, since a sanitized shared
# object under an unsanitized host fails for reasons of its own. And the
# hygiene test h06 runs again against the archive, so the signal and
# stderr guarantees are proved for a static link and not only for the
# shared library.
test-c-links flavour="debug": (_build-lib flavour) (build-otherlib flavour)
    #!/usr/bin/env bash
    set -euo pipefail
    lib="bin/{{ flavour }}"
    other="$lib/other"
    out="$lib/links"
    mkdir -p "$out"
    cflags=(-std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Werror
        -fsanitize=address,undefined -pthread
        -Iinclude -Ictests -Ictests/support)
    rpath="-Wl,-rpath,$PWD/$lib:$PWD/$other"
    for f in ctests/links/l[0-9]*.c; do
        name=$(basename "$f" .c)
        gcc "${cflags[@]}" "$f" -L"$lib" -L"$other" -ljmap_client -lother \
            "$rpath" -o "$out/$name-shared-jmap-first"
        gcc "${cflags[@]}" "$f" -L"$lib" -L"$other" -lother -ljmap_client \
            "$rpath" -o "$out/$name-shared-other-first"
        gcc "${cflags[@]}" -DOTHER_NEEDS_NIMMAIN "$f" \
            "$lib/libjmap_client.a" "$other/libother.a" \
            -o "$out/$name-static-jmap-first"
        gcc "${cflags[@]}" -DOTHER_NEEDS_NIMMAIN "$f" \
            "$other/libother.a" "$lib/libjmap_client.a" \
            -o "$out/$name-static-other-first"
        for exe in "$out/$name"-{shared,static}-{jmap,other}-first; do
            "$exe"
        done
    done
    gcc -std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Werror -fPIC -shared \
        -Iinclude -Ictests -Ictests/support ctests/links/plugin.c \
        "$lib/libjmap_client.a" "$other/libother.a" \
        -pthread -o "$out/libplugin.so"
    gcc -std=c11 -Wall -Wextra -Werror ctests/links/plugin_host.c -ldl \
        -o "$out/plugin_host"
    "$out/plugin_host" "$out/libplugin.so"
    # h06 and its two controls, each against the archive. The second
    # Nim library's archive goes first in the control that starts it, as
    # in the l01 static-other-first link.
    h06=ctests/hygiene/h06_signals_stderr.c
    gcc "${cflags[@]}" "$h06" "$lib/libjmap_client.a" -o "$out/h06-static"
    gcc "${cflags[@]}" -DCONTROL_OTHER_NIM "$h06" "$other/libother.a" \
        "$lib/libjmap_client.a" -o "$out/h06-static-other-nim"
    gcc "${cflags[@]}" -DCONTROL_STDERR "$h06" "$lib/libjmap_client.a" \
        -o "$out/h06-static-stderr"
    for exe in h06-static h06-static-other-nim h06-static-stderr; do
        "$out/$exe"
    done
    echo "All C link tests passed"

# A Nim consumer may wrap import jmap_client in a shared library of its
# own. That build has no -d:jmcRuntime, so it must link as it always
# has, with its own NimMain and without the runtime file. And
# -d:jmcRuntime outside a library build must stop at runtime.nim's
# error, not compile into something that never starts: the second check
# greps for that error's text, so an unrelated failure does not pass it.
lint-runtime-define:
    #!/usr/bin/env bash
    set -euo pipefail
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    nim c --hints:off --app:lib -d:ssl --nimcache:"$tmp/nimcache" \
        -o:"$tmp/consumer.so" src/jmap_client.nim
    test -s "$tmp/consumer.so"
    echo "consumer --app:lib build links without the runtime file"
    if nim check --hints:off -d:jmcRuntime src/jmap_client.nim >"$tmp/check.txt" 2>&1; then
        echo "nim check -d:jmcRuntime outside a library build succeeded" >&2
        exit 1
    fi
    if ! grep -q -- "-d:jmcRuntime is for the library build alone" "$tmp/check.txt"; then
        echo "nim check -d:jmcRuntime failed, but not with runtime.nim's error:" >&2
        cat "$tmp/check.txt" >&2
        exit 1
    fi
    echo "-d:jmcRuntime outside a library build stops at runtime.nim's error"

# Compile and run every ctests/hygiene test against one flavour of the
# shipped shared library: the lifecycle and the process-wide setters,
# seen from a host. The race in h01 is not deterministic, so it runs
# three times; a start that is not once-only fails at least one run.
#
# A test that names a CONTROL_* macro is also built once with each
# control it names defined, as its own program, so a check that cannot
# fail is caught: the controls run in CI with the test. The
# CONTROL_OTHER_NIM build links the second Nim library's archive, whose
# NimMain the control calls.
test-c-hygiene flavour="debug": (_build-lib flavour) (build-otherlib flavour)
    #!/usr/bin/env bash
    set -euo pipefail
    lib="bin/{{ flavour }}"
    other="$lib/other"
    out="$lib/hygiene"
    mkdir -p "$out"
    cflags=(-std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Werror
        -fsanitize=address,undefined -pthread
        -Iinclude -Ictests -Ictests/support)
    link=(-L"$lib" -ljmap_client -Wl,-rpath,"$PWD/$lib")
    # grep exits 1 for "no match", which is a test without controls, and 2
    # or more for an error, which must not read as the same thing.
    controls_of() {
        local found rc=0
        found=$(grep -o 'CONTROL_[A-Z_]*' "$1") || rc=$?
        if [ "$rc" -gt 1 ]; then
            echo "cannot read the controls of $1 (grep exit $rc)" >&2
            return 1
        fi
        if [ -n "$found" ]; then
            printf '%s\n' "$found" | sort -u
        fi
    }
    programs=()
    for f in ctests/hygiene/h[0-9]*.c; do
        name=$(basename "$f" .c)
        gcc "${cflags[@]}" "$f" "${link[@]}" -o "$out/$name"
        programs+=("$name")
        # An assignment, not a loop over the substitution, so that a
        # failure of controls_of stops the recipe under set -e.
        controls=$(controls_of "$f")
        for control in $controls; do
            extra=()
            if [ "$control" = CONTROL_OTHER_NIM ]; then
                extra=("$other/libother.a")
            fi
            exe="$name-$(echo "${control#CONTROL_}" | tr 'A-Z_' 'a-z-')"
            gcc "${cflags[@]}" -D"$control" "$f" "${extra[@]}" "${link[@]}" \
                -o "$out/$exe"
            programs+=("$exe")
        done
    done
    # Every program runs, so a failing main program does not hide whether
    # its controls still catch what they should.
    failed=()
    for name in "${programs[@]}"; do
        runs=1
        if [ "$name" = h01_first_call_race ]; then
            runs=3
        fi
        for _ in $(seq "$runs"); do
            if ! "$out/$name"; then
                failed+=("$name")
                break
            fi
        done
    done
    if [ "${#failed[@]}" -ne 0 ]; then
        echo "C hygiene tests failed: ${failed[*]}" >&2
        exit 1
    fi
    echo "All C hygiene tests passed"

# Run the canned suite again with pointer-tracking allocator hooks
# installed before the first call, under ctests/hygiene/hooks_main.c:
# the hooks must see allocations, never be handed a pointer they did
# not return, and hold nothing once every handle is freed and the
# library cleaned up. The two mains are compiled apart, because a
# -Dmain=canned_main on one compile of both would rename both. Every
# test runs, so one failure does not hide the rest. A test that defines
# canned_never_starts is held to zero allocations instead of some.
test-c-hooks flavour="debug": (_build-lib flavour)
    #!/usr/bin/env bash
    set -euo pipefail
    lib="bin/{{ flavour }}"
    out="$lib/hooks"
    mkdir -p "$out"
    gcc -std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Werror \
        -fsanitize=address,undefined -pthread \
        -Iinclude -Ictests -Ictests/support \
        -c ctests/hygiene/hooks_main.c -o "$out/hooks_main.o"
    failed=()
    for f in ctests/t*.c; do
        name=$(basename "$f" .c)
        gcc -std=c99 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Werror \
            -fsanitize=address,undefined -Dmain=canned_main \
            -Iinclude -c "$f" -o "$out/$name.o"
        gcc -fsanitize=address,undefined -pthread "$out/hooks_main.o" "$out/$name.o" \
            -L"$lib" -ljmap_client -Wl,-rpath,"$PWD/$lib" -o "$out/$name"
        echo "== $name"
        if ! "$out/$name"; then
            failed+=("$name")
        fi
    done
    if [ "${#failed[@]}" -ne 0 ]; then
        echo "C hooks tests failed: ${failed[*]}" >&2
        exit 1
    fi
    echo "All C hooks tests passed"

# Build the test flavour: the library plus the jmap_test_* observers of
# tests/mcabi_testlib.nim, into bin/<flavour>/test. The extra names join
# the allowlist, so the flavour exports exactly the header's functions
# and the test list, which the shared-exports gate then proves. Never
# shipped: the shipped library is built from src/jmap_client.nim alone.
build-test-flavour flavour="debug":
    #!/usr/bin/env bash
    set -euo pipefail
    JMC_NIM_FLAGS='{{ lib_flags }}' scripts/build_library.sh {{ flavour }} \
        tests/mcabi_testlib.nim jmap_client_test bin/{{ flavour }}/test \
        ctests/support/test-allowlist.txt
    scripts/binary_gates.sh shared-exports bin/{{ flavour }}/test jmap_client_test

# Compile and run every ctests/flavour test against the test flavour:
# what a host cannot see through the shipped library, such as how many
# times the runtime started. The race in f01 is not deterministic, so
# each test runs three times; a start that is not once-only fails at
# least one run.
#
# A test runs against every flavour unless its opening comment has a
# line " * flavours: <names>", which limits it to the flavours named.
test-c-flavour flavour="debug": (build-test-flavour flavour)
    #!/usr/bin/env bash
    set -euo pipefail
    lib="bin/{{ flavour }}/test"
    out="$lib/flavour"
    mkdir -p "$out"
    tests=()
    for f in ctests/flavour/f*.c; do
        only=$(sed -n 's/^ \* flavours: //p' "$f")
        # A misspelt name would match no flavour and switch the test off
        # everywhere without a word, so a name that is not a flavour is
        # an error.
        for word in $only; do
            case "$word" in
            debug | release) ;;
            *)
                echo "$f: unknown flavour '$word' in its flavours line" \
                    "(expected debug or release)" >&2
                exit 1
                ;;
            esac
        done
        if [ -z "$only" ] || [[ " $only " == *" {{ flavour }} "* ]]; then
            tests+=("$f")
        fi
    done
    # A gate that runs nothing must not report a pass.
    if [ "${#tests[@]}" -eq 0 ]; then
        echo "no C flavour test selects the {{ flavour }} flavour" >&2
        exit 1
    fi
    for f in "${tests[@]}"; do
        name=$(basename "$f" .c)
        gcc -std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Werror \
            -fsanitize=address,undefined -pthread \
            -Iinclude -Ictests -Ictests/support "$f" \
            -L"$lib" -ljmap_client_test -Wl,-rpath,"$PWD/$lib" -o "$out/$name"
    done
    for f in "${tests[@]}"; do
        name=$(basename "$f" .c)
        for _ in 1 2 3; do
            "$out/$name"
        done
    done
    echo "All C flavour tests passed"

# Compile and run the C unit tests of the runtime file on its own, with
# the Nim entry points stubbed out: everything that must work before
# the Nim runtime exists is tested without it. JMC_RUNTIME_FILE keeps
# the allocation macros out, so the test can call libc and the
# trampolines side by side.
test-c-unit:
    #!/usr/bin/env bash
    set -euo pipefail
    mkdir -p bin/unit
    gcc -std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Werror \
        -fsanitize=address,undefined -pthread -DJMC_RUNTIME_FILE \
        -Iinclude -Isrc/jmap_client/internal -Ictests/support \
        ctests/unit/u01_runtime.c src/jmap_client/internal/jmc_runtime.c \
        -o bin/unit/u01_runtime
    bin/unit/u01_runtime

# =============================================================================
# TESTING
# =============================================================================

# Run all tests except those in tests/testament_skip.txt (see test-full for everything)
test:
    #!/usr/bin/env bash
    set -euo pipefail
    shopt -s inherit_errexit
    cleanup() { find tests/ -name 'megatest' -type f -delete; find tests/ -name 'megatest.nim' -type f -delete; }
    trap cleanup EXIT
    echo "Running tests (excluding slow tests from tests/testament_skip.txt)..."
    testament --backendLogging:off --skipFrom:tests/testament_skip.txt all
    echo "All tests passed"

# Run tests with verbose output
test-verbose:
    @echo "Running tests (verbose)..."
    testament --verbose all
    @echo "All tests passed"

# Run the devcontainer script tests (not part of `ci`, which mirrors
# .github/workflows/ci.yml)
test-devcontainer:
    bash .devcontainer/tests/run.sh

# Run specific test file
test-file file:
    @echo "Running test: {{ file }}"
    testament pat {{ file }}

# The decode tests too slow for `test`, which skip-lists them: the 45 MB
# email list under the default limits, and the no-leak sweep of malformed
# bodies. Each runs as `test-file` runs it. Not part of `ci`: slow work
# stays off the merge path, and runs here or through the on-request
# .github/workflows/slow-tests.yml.
test-slow-decode:
    testament pat tests/stress/tbulk_decode.nim
    testament pat tests/memory/tmem_no_leak.nim

# =============================================================================
# FUZZING
# =============================================================================

# Build every libFuzzer target of fuzz/targets.nim into tmp/fuzz/bin/
# (clang-19, libclang-rt-19-dev and llvm-19 from apt).
fuzz-build:
    scripts/build_fuzz.sh

# The short fixed fuzz run. Not part of `ci`: it runs here or through the
# on-request .github/workflows/fuzz.yml. The planted control runs first
# and must crash, with libFuzzer's deadly-signal report and an abort
# frame: a build that lost its coverage counters or its fatal hooks would
# otherwise pass every target without finding anything. Then each decode
# target replays the captured fixtures and fuzzes from a fixed seed for a
# fixed run count, the whole process killed at 10 s. Each corpus is
# rebuilt from the seeds every time, so two runs fuzz the same inputs.
# Leak detection is on: every target ran clean with it on Nim 2.2.14,
# because the readers return through var parameters and the doors bind
# before ok().
# A target whose seeds and runs do not fit well inside 8 s on a hosted
# runner gets a lower count here; the 10 s cap is never raised. The counts
# below 20,000 each finish in about 3 s on one devcontainer core. A target
# that runs out of time stops at 8 s with exit 0 but fewer runs than its
# count, and that fails the gate: the run count is part of what is fixed.
fuzz-ci: fuzz-build
    #!/usr/bin/env bash
    set -euo pipefail
    shopt -s inherit_errexit
    declare -A runs=(
        [fuzz_session]=12000 [fuzz_envelope]=20000 [fuzz_problem]=20000
        [fuzz_method_error]=20000
        [fuzz_get_email]=5000 [fuzz_get_partial_email]=5000
        [fuzz_get_mailbox]=3000 [fuzz_get_thread]=5000 [fuzz_get_identity]=6000
        [fuzz_get_submission]=5000 [fuzz_get_vacation]=6000
        [fuzz_set_email]=12000 [fuzz_set_mailbox]=12000 [fuzz_set_identity]=12000
        [fuzz_set_submission]=12000 [fuzz_set_vacation]=12000
        [fuzz_copy_email]=12000 [fuzz_import_email]=12000
        [fuzz_parse_email]=12000 [fuzz_snippets]=5000
        [fuzz_changes]=12000 [fuzz_mailbox_changes]=12000 [fuzz_query]=5000
        [fuzz_query_changes]=12000 [fuzz_scanner]=20000
    )
    fuzz=tmp/fuzz
    mkdir -p "$fuzz/logs"
    # The table and the library must name the same targets: a target added
    # to fuzz/targets.nim and not here would never run.
    built=$(scripts/build_fuzz.sh --list | grep -vx fuzz_planted)
    listed=$(printf '%s\n' "${!runs[@]}" | sort)
    if [ "$built" != "$listed" ]; then
        diff <(echo "$listed") <(echo "$built") >&2 || true
        echo "fuzz-ci: the run table (<) and the built targets (>) differ" >&2
        exit 1
    fi
    log="$fuzz/logs/fuzz_planted.txt"
    status=0
    timeout --signal=KILL 10 "$fuzz/bin/fuzz_planted" -seed=1 -max_total_time=8 \
        -artifact_prefix="$fuzz/" >"$log" 2>&1 || status=$?
    if [ "$status" -eq 0 ] || [ "$status" -eq 137 ] ||
        ! grep -q 'ERROR: libFuzzer: deadly signal' "$log" ||
        ! grep -qE '#[0-9]+ .* in abort ' "$log"; then
        tail -n 30 "$log" >&2
        echo "fuzz-ci: the planted control did not crash through abort() (exit $status)" >&2
        exit 1
    fi
    echo "fuzz_planted: crashed as planted (exit $status)"
    failed=()
    for name in $listed; do
        bin="$fuzz/bin/$name"
        corpus="$fuzz/corpus/$name"
        log="$fuzz/logs/$name.txt"
        if [ ! -x "$bin" ]; then
            echo "$name: no binary at $bin" >&2
            failed+=("$name")
            continue
        fi
        rm -rf "$corpus"
        mkdir -p "$corpus"
        cp tests/testdata/captured/*.json "$corpus/"
        status=0
        timeout --signal=KILL 10 "$bin" "$corpus" -seed=1 -runs="${runs[$name]}" \
            -max_total_time=8 -rss_limit_mb=4096 -detect_leaks=1 \
            -artifact_prefix="$fuzz/" >"$log" 2>&1 || status=$?
        case "$status" in
        0)
            # A run cut short by -max_total_time also exits 0; only the
            # configured count is the fixed run the gate promises.
            done_runs=$(sed -n 's/^Done \([0-9][0-9]*\) runs in .*/\1/p' "$log")
            if [ -z "$done_runs" ] || [ "$done_runs" -lt "${runs[$name]}" ]; then
                echo "$name: ran ${done_runs:-no} of ${runs[$name]} runs before -max_total_time (log: $log)" >&2
                failed+=("$name")
            else
                echo "$name: $(grep -E '^Done ' "$log")"
            fi
            ;;
        137)
            echo "$name: killed at 10 s" >&2
            failed+=("$name")
            ;;
        *)
            tail -n 40 "$log" >&2
            echo "$name: exit $status (log: $log)" >&2
            failed+=("$name")
            ;;
        esac
    done
    if [ "${#failed[@]}" -gt 0 ]; then
        echo "fuzz-ci: failed: ${failed[*]}" >&2
        exit 1
    fi
    echo "fuzz-ci passed: $(echo "$listed" | wc -l) targets"

# Fuzz one target for as long as asked, from a corpus kept between runs in
# tmp/fuzz/campaign/<name>/ (fuzz-ci rebuilds its own every time):
# `just fuzz get_email 600`. The fuzz workflow runs it on request when
# given a target and a duration.
fuzz name seconds: fuzz-build
    #!/usr/bin/env bash
    set -euo pipefail
    bin="tmp/fuzz/bin/fuzz_{{ name }}"
    test -x "$bin" || { echo "no fuzz target {{ name }}: $(scripts/build_fuzz.sh --list | sed 's/^fuzz_//' | tr '\n' ' ')" >&2; exit 1; }
    corpus="tmp/fuzz/campaign/{{ name }}"
    mkdir -p "$corpus"
    cp -n tests/testdata/captured/*.json "$corpus/"
    "$bin" "$corpus" -max_total_time={{ seconds }} -rss_limit_mb=4096 -detect_leaks=1 \
        -artifact_prefix=tmp/fuzz/

# Run unit tests only
test-unit:
    @echo "Running unit tests..."
    testament cat unit

# Run serialisation tests only
test-serde:
    @echo "Running serde tests..."
    testament cat serde

# Run property-based tests only (excludes slow tests from tests/testament_skip.txt)
test-prop:
    @echo "Running property tests..."
    testament --skipFrom:tests/testament_skip.txt cat property

# Run RFC/scenario compliance tests only
test-rfc:
    @echo "Running compliance tests..."
    testament cat compliance

# Run stress and adversarial tests only
test-stress:
    @echo "Running stress tests..."
    testament cat stress

# Run test categories in parallel (faster CI)
test-parallel:
    #!/usr/bin/env bash
    set -euo pipefail
    shopt -s inherit_errexit
    cleanup() { find tests/ -name 'megatest' -type f -delete; find tests/ -name 'megatest.nim' -type f -delete; }
    trap cleanup EXIT
    echo "Running tests in parallel by category (excluding tests/testament_skip.txt)..."
    testament --backendLogging:off --skipFrom:tests/testament_skip.txt cat unit &
    testament --backendLogging:off --skipFrom:tests/testament_skip.txt cat serde &
    testament --backendLogging:off --skipFrom:tests/testament_skip.txt cat property &
    testament --backendLogging:off --skipFrom:tests/testament_skip.txt cat compliance &
    testament --backendLogging:off --skipFrom:tests/testament_skip.txt cat stress &
    testament --backendLogging:off --skipFrom:tests/testament_skip.txt cat memory &
    wait
    echo "All parallel tests passed"

# Run tests and generate HTML report
test-report:
    @echo "Running tests with report..."
    testament all
    testament html
    @echo "Test report: testresults.html"

# Run every test including slow ones from tests/testament_skip.txt and
# the live integration suite, sharded by server for parallelism. Each
# shard logs to testresults/test-full/<shard>.log; live output is
# prefixed [stalwart] / [james] / [cyrus] / [joinable] per line for
# attribution. Fail-fast: first failing shard SIGTERMs siblings.
# Requires at least one of Stalwart, James, or Cyrus to be up; every
# configured target is probed before any shard spawns, so a stale
# /tmp env file naming a stopped server aborts here rather than
# failing every live test with a DNS error. Not part of `ci`; the
# on-request slow-tests and integration workflows cover its halves.
test-full:
    #!/usr/bin/env bash
    set -m
    set -uo pipefail
    .devcontainer/scripts/require-live-targets.sh || exit 1
    declare -A shard_pids=()
    declare -A shard_logs=()
    cleanup() {
        for pid in "${shard_pids[@]:-}"; do
            kill -TERM -- "-${pid}" 2>/dev/null || true
        done
        rm -rf tests/integration/live-stalwart tests/integration/live-james tests/integration/live-cyrus
        find tests/ -name 'megatest' -type f -delete
        find tests/ -name 'megatest.nim' -type f -delete
    }
    trap cleanup EXIT
    mkdir -p testresults/test-full
    rm -f testresults/test-full/*.log

    # Pre-clean stale build artefacts that would defeat testament. A
    # tests/<cat>/ directory containing zero .nim files trips
    # categories.nim:752's "Invalid category" assertion in 'all' mode --
    # this is the failure mode after a branch switch where one branch
    # added a test category the other never had, but the compiled
    # binary lingers as an untracked file. Skip testdata which holds
    # captured JSON fixtures and is whitelisted by testament itself.
    for d in tests/*/; do
        name=$(basename "$d")
        [ "$name" = "testdata" ] && continue
        if [ -z "$(find "$d" -name '*.nim' -type f -print -quit 2>/dev/null)" ]; then
            echo "test-full: pruning stale category dir with no .nim sources: $d"
            rm -rf "$d"
        fi
    done

    # Phase 1 — every test except live execution. Live tests are in the
    # megatest binary but their bodies short-circuit via
    # loadLiveTestTargets().isOk when no JMAP_TEST_* env vars are sourced.
    run_joinable_shard() {
        local name="joinable"
        local log="testresults/test-full/${name}.log"
        shard_logs[$name]="$log"
        (
            stdbuf -oL -eL testament --backendLogging:off --colors:off all 2>&1 \
                | awk -v prefix="[${name}] " '{ gsub(/\033\[[0-9;]*m/, ""); print prefix $0; fflush(); }' \
                | tee "${log}"
            exit "${PIPESTATUS[0]}"
        ) &
        shard_pids[$name]=$!
    }

    # Phase 2 — one shard per server. Each shard hardlinks every .nim in
    # tests/integration/live/ into tests/integration/live-<name>/ so the
    # three concurrent compiles write their per-test binary outputs to
    # disjoint paths (Nim emits the binary next to the source file;
    # without per-shard source dirs we get "Text file busy" races on
    # the shared output path).
    run_live_shard() {
        local name="$1" envfile="$2"
        local log="testresults/test-full/${name}.log"
        local shard_dir="tests/integration/live-${name}"
        shard_logs[$name]="$log"
        rm -rf "$shard_dir"
        mkdir -p "$shard_dir"
        cp -al tests/integration/live/*.nim "$shard_dir/"
        (
            . "${envfile}"
            stdbuf -oL -eL testament --backendLogging:off --colors:off \
                pat "${shard_dir}/*_live.nim" -- -d:jmapLiveShard 2>&1 \
                | awk -v prefix="[${name}] " '{ gsub(/\033\[[0-9;]*m/, ""); print prefix $0; fflush(); }' \
                | tee "${log}"
            exit "${PIPESTATUS[0]}"
        ) &
        shard_pids[$name]=$!
    }

    echo "=== test-full: spawning shards ==="
    run_joinable_shard

    if [ -f /tmp/stalwart-env.sh ]; then
        run_live_shard stalwart /tmp/stalwart-env.sh
    fi
    if [ -f /tmp/james-env.sh ]; then
        run_live_shard james /tmp/james-env.sh
    fi
    if [ -f /tmp/cyrus-env.sh ]; then
        run_live_shard cyrus /tmp/cyrus-env.sh
    fi

    failed_shards=()
    remaining=${#shard_pids[@]}
    while [ "$remaining" -gt 0 ]; do
        finished_pid=""
        rc=0
        wait -n -p finished_pid || rc=$?
        if [ -z "$finished_pid" ] || [ "$rc" -eq 127 ]; then
            break
        fi
        for name in "${!shard_pids[@]}"; do
            if [ "${shard_pids[$name]}" = "$finished_pid" ]; then
                unset 'shard_pids[$name]'
                if [ "$rc" -ne 0 ]; then
                    failed_shards+=("$name")
                fi
                break
            fi
        done
        remaining=$((remaining - 1))
        if [ "$rc" -ne 0 ]; then
            for nm in "${!shard_pids[@]}"; do
                kill -TERM -- "-${shard_pids[$nm]}" 2>/dev/null || true
            done
            wait 2>/dev/null || true
            break
        fi
    done

    echo ""
    echo "=== test-full: summary ==="
    if [ ${#failed_shards[@]} -eq 0 ]; then
        echo "All shards passed. Logs in testresults/test-full/."
        exit 0
    fi
    echo "FAILED: ${failed_shards[*]}"
    for name in "${failed_shards[@]}"; do
        echo ""
        echo "================== [${name}] FAILURE LOG ================="
        cat "${shard_logs[$name]}" 2>/dev/null || echo "(no log captured)"
        echo "============== [${name}] END FAILURE LOG ================="
    done
    exit 1

# =============================================================================
# CODE QUALITY
# =============================================================================

# Every C file in the tree. The header is included deliberately: it is
# hand-curated prose around generated-looking declarations, and leaving it
# out would mean the one file most often edited by hand is the one file
# with no mechanical check on its layout.
c_sources := "include/*.h ctests/*.c ctests/*.h ctests/support/*.h ctests/unit/*.c ctests/links/*.c ctests/hygiene/*.c ctests/flavour/*.c src/jmap_client/internal/*.c src/jmap_client/internal/*.h examples/jmap-c-cli/*.c fuzz/*.c"

# Format all source files (Nim via nph, C via clang-format)
fmt: fmt-c
    @echo "Formatting source files..."
    nph src/ tests/ ctests/ fuzz/
    @echo "Formatting complete"

# Check formatting without modifying (CI-friendly)
fmt-check: fmt-c-check
    @echo "Checking formatting..."
    nph --check src/ tests/ ctests/ fuzz/
    @echo "Formatting check passed"

# Show diff of formatting changes
fmt-diff:
    @echo "Showing formatting diff..."
    nph --diff src/ tests/ ctests/ fuzz/

# Format C sources against the stock LLVM style in .clang-format
fmt-c:
    @echo "Formatting C sources..."
    clang-format -i {{ c_sources }}
    @echo "C formatting complete"

# Check C formatting without modifying (CI-friendly)
fmt-c-check:
    @echo "Checking C formatting..."
    clang-format --dry-run --Werror {{ c_sources }}
    @echo "C formatting check passed"

# Lint source files (Nim compile-time checks)
lint:
    @echo "Running lint checks..."
    nim check src/jmap_client.nim
    @echo "Lint checks passed"

# Lint every src/ module as its own entry point — catches effect-analysis
# failures in modules not yet transitively reachable from src/jmap_client.nim
# (e.g. a new module awaiting a re-export). Complements `lint`, which only

# sees the transitive closure from the library entry point.
lint-isolated:
    #!/usr/bin/env bash
    set -euo pipefail
    shopt -s inherit_errexit
    echo "Running isolated nim check over every src/ module..."
    find src -name '*.nim' -type f -print0 | \
        xargs -0 -n1 -P"$(nproc)" bash -c '
            file="$1"
            if ! output=$(nim check --hints:off "$file" 2>&1); then
                printf "\n=== FAIL: %s ===\n%s\n" "$file" "$output"
                exit 1
            fi
        ' --
    echo "Isolated lint passed"

# Enforce --styleCheck:error + --hintAsError:Name over every src/ module.
# Per-file iteration (not a single transitive pass) so orphan modules — files
# not yet imported from the library entry point — are also covered; that
# matches lint-isolated's rationale. --errorMax:0 keeps the compiler going
# so every style error is listed, and any style error fails the recipe,
# a dependency's included: it is fixed in that dependency's fork, never
# filtered here. Tests are deliberately excluded — testament
# specs use underscored block names (rfc8620_S1_2_... / regression_2026_03_...)

# by convention.
lint-style:
    #!/usr/bin/env bash
    set -euo pipefail
    shopt -s inherit_errexit
    echo "Running styleCheck:error + hintAsError:Name over every src/ module..."
    find src -name '*.nim' -type f -print0 | \
        xargs -0 -n1 -P"$(nproc)" bash -c '
            file="$1"
            output=$(nim check --errorMax:0 --hints:off --styleCheck:error --hintAsError:Name "$file" 2>&1 || true)
            src_errors=$(echo "$output" | grep -E "Error: .* should be" || true)
            if [[ -n "$src_errors" ]]; then
                printf "\n=== FAIL: %s ===\n%s\n" "$file" "$src_errors"
                exit 1
            fi
        ' --
    echo "Style check passed"

# Enforce the public/internal boundary (A1, P5). Fails CI on any
# `import jmap_client/internal/...` outside src/jmap_client/** or
# tests/**.
lint-internal-boundary:
    @echo "Running H10 internal-boundary lint..."
    nim r --hints:off --warnings:off tests/lint/th10_internal_boundary.nim
    @echo "H10 internal-boundary lint passed"

# Enforce the typed-builder JsonNode prohibition (A5, P19). Fails CI
# on any `add<Entity><Method>*` proc that acquires a JsonNode
# parameter outside the documented allowlist (addEcho,
# addCapabilityInvocation, addInvocation).
lint-typed-builder-jsonnode:
    @echo "Running H11 typed-builder JsonNode lint..."
    nim r --hints:off --warnings:off tests/lint/h11_typed_builder_no_jsonnode.nim
    @echo "H11 typed-builder JsonNode lint passed"

# Enforce the post-A8 invariant: zero public `distinct` types under
# src/. Sealed Pattern-A objects are the only permitted value-carrier
# shape (P15). Catches regression on the seal that binds external
# consumers.
lint-sealed-distinct:
    @echo "Running H1 sealed-distinct lint..."
    nim r --hints:off --warnings:off tests/lint/h1_sealed_distinct_construction.nim
    @echo "H1 sealed-distinct lint passed"

# H1b fallible-ctor ∩ public-arm lint. Backs the closed-A8 invariant
# (P15, P16): a public case object built by a fallible smart constructor
# must not expose a public arm over a raw, externally-constructible
# payload (the empty-NOTIFY hole A30b sealed on SubmissionParam).
lint-fallible-ctor-public-arm:
    @echo "Running H1b fallible-ctor public-arm lint..."
    nim r --hints:off --warnings:off tests/lint/h1b_fallible_ctor_public_arm.nim
    @echo "H1b fallible-ctor public-arm lint passed"

# Enforce the A9 + A13 + A19 outcome: no exported symbol on
# src/jmap_client/** carries a *ForTest* / *ForTesting* / setSessionFor* /
# lastRaw* / last*Response* / last*Request* shape (P5, P8, P14).
lint-h12-no-test-backdoors:
    @echo "Running H12 test-backdoor-symbol lint..."
    nim r --hints:off --warnings:off tests/lint/h12_no_test_backdoor_symbols.nim
    @echo "H12 test-backdoor-symbol lint passed"

# H22 banned imports. No module under src/ imports a standard module
# that hands Nim code a buffer libc allocated: under the forced include
# the library's free goes to the host's hooks, which never saw it.
lint-banned-imports:
    @echo "Running H22 banned-import lint..."
    nim r --hints:off --warnings:off tests/lint/h22_banned_imports.nim
    @echo "H22 banned-import lint passed"

# H23 reader modules. The typed reader is impure and reached only through
# the pure doors: a read_*.nim module is imported only by another reader
# module or a door; nothing under src/ casts effects away; readers, doors
# and the scanner hold no cast and no std/json, and start with their push
# pragma; no file under src/ calls parseJson.
lint-reader-modules:
    @echo "Running H23 reader-module lint..."
    nim r --hints:off --warnings:off tests/lint/h23_reader_modules.nim
    @echo "H23 reader-module lint passed"

# H24 one results. Nim drops a repeated --path and lets the last new one
# win, so a stray copy of `results` on the search path silently replaces
# the pinned fork. The probe imports every decode dependency; exactly one
# results.nim may be processed, it must come from a nimble package
# directory, and that directory must be the one nimble.lock names (nimble
# keeps every installed copy, so the package name alone does not tell
# the fork from upstream). json_serialization/pkg/results.nim is that
# package's adapter module, not a copy of `results`, so it is not counted.
lint-one-results:
    #!/usr/bin/env bash
    set -euo pipefail
    echo "Running H24 one-results lint..."
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    if ! nim c --compileOnly --processing:filenames --listFullPaths:on \
        --nimcache:"$tmp/nimcache" tests/lint/h24_deps_probe.nim \
        > "$tmp/compile.log" 2>&1; then
        cat "$tmp/compile.log"
        echo "H24: the dependency probe does not compile" >&2
        exit 1
    fi
    grep -E '/results\.nim' "$tmp/compile.log" \
        | grep -v '/json_serialization/pkg/' > "$tmp/results.txt" || true
    test -s "$tmp/results.txt" || { echo "H24: no results.nim was processed" >&2; exit 1; }
    count="$(wc -l < "$tmp/results.txt")"
    if [ "$count" -ne 1 ]; then
        cat "$tmp/results.txt"
        echo "H24: $count results.nim files processed, expected exactly one" >&2
        exit 1
    fi
    file="$(sed -E 's|.* (/[^ ]*/results\.nim)( .*)?$|\1|' "$tmp/results.txt")"
    dir="$(dirname "$file")"
    nimble path results > "$tmp/pkgs.txt"
    test -s "$tmp/pkgs.txt" || { echo "H24: nimble knows no results package" >&2; exit 1; }
    if ! grep -qxF -- "$dir" "$tmp/pkgs.txt"; then
        echo "H24: $file is not in a nimble package directory:" >&2
        cat "$tmp/pkgs.txt" >&2
        exit 1
    fi
    sum="$(jq -er '.packages.results.checksums.sha1' nimble.lock)"
    url="$(jq -er '.packages.results.url' nimble.lock)"
    case "$(basename "$dir")" in
    *-"$sum") ;;
    *)
        echo "H24: $file is not the locked package (checksum $sum, $url)" >&2
        exit 1
        ;;
    esac
    echo "H24 one-results lint passed: $file ($url)"

# Regenerate the closed-set module-paths snapshot from the
# filesystem. Developer convenience for legitimate path changes —
# review the diff before committing and tag the PR
# [MODULE-PATH-CHANGE]. CI does not run this recipe.
freeze-module-paths:
    @echo "Regenerating tests/wire_contract/module-paths.txt..."
    @mkdir -p tests/wire_contract
    @{ echo jmap_client; \
       { ls src/jmap_client/*.nim 2>/dev/null || true; } \
         | sed 's|^src/||; s|\.nim$||'; \
     } | sort -u > tests/wire_contract/module-paths.txt
    @echo "Snapshot regenerated. Review the diff before committing."

# The Nim version has one registry, mise.toml's NIM_VERSION (which CI
# greps to decide what to build), and one copy, the nimble `requires`
# floor (which decides what a consumer must have). The devcontainer image
# no longer holds a copy: initialize.sh reads the registry into
# .devcontainer/.env, the Compose build arg reads that, and the Dockerfile
# ARG has no default. They drifted apart silently before this gate
# existed, so it checks both that the floor matches the registry and
# that the two image-build sites still read it rather than a literal
# that could drift again.
lint-nim-version:
    #!/usr/bin/env bash
    set -euo pipefail
    echo "Running Nim version drift lint..."
    status=0
    expected="$(sed -n 's/^NIM_VERSION = "\(.*\)"$/\1/p' mise.toml)"
    floor="$(sed -n 's/^requires "nim >= \(.*\)"$/\1/p' jmap_client.nimble)"
    if [ -z "$expected" ]; then
        echo "  ERROR: mise.toml has no NIM_VERSION" >&2
        exit 1
    fi
    if [ -z "$floor" ]; then
        echo "  ERROR: jmap_client.nimble has no nim requires floor" >&2
        status=1
    elif [ "$floor" != "$expected" ]; then
        echo "  ERROR: jmap_client.nimble says $floor, mise.toml says $expected" >&2
        status=1
    fi
    if ! grep -qx 'ARG NIM_VERSION' .devcontainer/Dockerfile; then
        echo "  ERROR: .devcontainer/Dockerfile must declare ARG NIM_VERSION with no default" >&2
        status=1
    fi
    if ! grep -qE '^ *NIM_VERSION: \$\{NIM_VERSION:\?' .devcontainer/docker-compose.yml; then
        echo "  ERROR: .devcontainer/docker-compose.yml must pass NIM_VERSION: \${NIM_VERSION:?...}" >&2
        status=1
    fi
    if ! grep -q 'mise.toml' .devcontainer/scripts/initialize.sh; then
        echo "  ERROR: .devcontainer/scripts/initialize.sh no longer reads mise.toml" >&2
        status=1
    fi
    [ "$status" -eq 0 ] || exit 1
    echo "Nim version drift lint passed (mise.toml and the nimble floor agree on $expected; image build reads the registry)"

# H13 module-path lock lint. Backs A10a/A10b (P1, P5, P6, P20,
# P23). Bidirectional comparison: top-level .nim files under
# src/jmap_client/ must match tests/wire_contract/module-paths.txt
# exactly.
lint-module-paths:
    @echo "Running H13 module-path lock lint..."
    nim r --hints:off --warnings:off tests/lint/h13_module_path_lock.nim
    @echo "H13 module-path lock lint passed"

# Regenerate the H15 error-message snapshot. Developer convenience for
# legitimate format changes — review the diff before committing and
# tag the PR [ERR-MSG-CHANGE]. CI does not run this recipe.
freeze-error-messages:
    @echo "Regenerating tests/wire_contract/error-messages.txt..."
    @mkdir -p tests/wire_contract
    nim r --hints:off --warnings:off scripts/freeze_error_messages.nim \
      > tests/wire_contract/error-messages.txt.new
    @mv tests/wire_contract/error-messages.txt.new tests/wire_contract/error-messages.txt
    @echo "Snapshot regenerated. Review the diff before committing."

# H15 error-message snapshot lock lint. Backs A12 (P1, P5, P13, P18,
# P20). Bidirectional comparison: live message() projections must
# match tests/wire_contract/error-messages.txt exactly.
lint-error-messages:
    @echo "Running H15 error-message snapshot lint..."
    nim r --hints:off --warnings:off tests/lint/h15_error_message_snapshot.nim
    @echo "H15 error-message snapshot lint passed"

# Regenerate the public-API surface snapshot (A26/F6). Developer convenience
# for legitimate surface changes — review the diff before committing and tag
# the PR [API-CHANGE]. CI does not run this recipe.
# (private) Build the compiler-as-library API oracle, which derives the
# contract from the compiler's own post-sem symbol table (the api_surface text
# scraper is retired). Needs the compiler package: -d:nimcore + --path:$nim
# (the same prefix nimalyzer/`just analyse` uses; $nim expands to it).
_api-oracle:
    @nim c --hints:off --warnings:off -d:nimcore --path:'$nim' \
      -o:/tmp/jmap_api_oracle scripts/api_oracle.nim

freeze-api: _api-oracle
    @echo "Regenerating tests/wire_contract/public-api.txt..."
    @mkdir -p tests/wire_contract
    @API_ORACLE_MODE=api /tmp/jmap_api_oracle check --mm:arc --threads:on --panics:on \
      --path:src scripts/api_probe.nim \
      > tests/wire_contract/public-api.txt.new
    @mv tests/wire_contract/public-api.txt.new tests/wire_contract/public-api.txt
    @echo "Snapshot regenerated. Review the diff before committing."

# H16 public-API snapshot lock lint. Backs A26/F6 (P1, P5, P2). The symbols
# reachable through `import jmap_client` must match
# tests/wire_contract/public-api.txt exactly.
lint-public-api: _api-oracle
    @echo "Running H16 public-API snapshot lint..."
    @API_ORACLE_MODE=api /tmp/jmap_api_oracle check --mm:arc --threads:on --panics:on \
      --path:src scripts/api_probe.nim > /tmp/jmap_api_live.txt
    nim r --hints:off --warnings:off tests/lint/h16_public_api_snapshot.nim /tmp/jmap_api_live.txt
    @echo "H16 public-API snapshot lint passed"

# Regenerate the public-type-shape snapshot (A25/A25b). Developer convenience
# for legitimate type-shape changes — review the diff before committing and tag
# the PR [TYPE-SHAPE-CHANGE]. CI does not run this recipe.
freeze-type-shapes: _api-oracle
    @echo "Regenerating tests/wire_contract/type-shapes.txt..."
    @mkdir -p tests/wire_contract
    @API_ORACLE_MODE=type-shapes /tmp/jmap_api_oracle check --mm:arc --threads:on --panics:on \
      --path:src scripts/api_probe.nim \
      > tests/wire_contract/type-shapes.txt.new
    @mv tests/wire_contract/type-shapes.txt.new tests/wire_contract/type-shapes.txt
    @echo "Snapshot regenerated. Review the diff before committing."

# H17 type-shape snapshot lock lint. Backs A25 (P1, P2). The public-field
# signature of every public type must match tests/wire_contract/type-shapes.txt.
lint-type-shapes: _api-oracle
    @echo "Running H17 type-shape snapshot lint..."
    @API_ORACLE_MODE=type-shapes /tmp/jmap_api_oracle check --mm:arc --threads:on --panics:on \
      --path:src scripts/api_probe.nim > /tmp/jmap_shapes_live.txt
    nim r --hints:off --warnings:off tests/lint/h17_type_shape_snapshot.nim /tmp/jmap_shapes_live.txt
    @echo "H17 type-shape snapshot lint passed"

# H18 C-header inventory lint. Every {.exportc.} under src/ must be
# declared in include/jmap_client.h and vice versa, and every exportc
# pragma must carry dynlib, cdecl and raises: [].
lint-c-header:
    @echo "Running H18 C header inventory lint..."
    nim r --hints:off --warnings:off tests/lint/h18_c_header_inventory.nim
    @echo "H18 C header inventory lint passed"

# Regenerate the C-header snapshot. Developer convenience for a
# deliberate header change — review the diff before committing and tag
# the PR [C-ABI-CHANGE]. CI does not run this recipe.
snapshot-c-header:
    @echo "Regenerating tests/wire_contract/c-header.txt..."
    @mkdir -p tests/wire_contract
    @nim r --hints:off --warnings:off scripts/render_c_header.nim \
      > tests/wire_contract/c-header.txt.new
    @mv tests/wire_contract/c-header.txt.new tests/wire_contract/c-header.txt
    @echo "Snapshot regenerated. Review the diff before committing."

# H19 C-header snapshot lint. A change detector, not a compatibility
# promise: the library is pre-1.0 and its C ABI may still change, but a
# change to a parameter type, an enum ordinal or a version macro must be
# deliberate, so it fails here until tests/wire_contract/c-header.txt is
# regenerated.
lint-c-header-snapshot:
    @echo "Running H19 C-header snapshot lint..."
    @nim r --hints:off --warnings:off scripts/render_c_header.nim \
      > /tmp/jmap_c_header_live.txt
    nim r --hints:off --warnings:off tests/lint/h19_c_header_snapshot.nim \
      /tmp/jmap_c_header_live.txt
    @echo "H19 C-header snapshot lint passed"

# H20 C-header type cross-check. A change detector, not a compatibility
# promise. Nothing else compares the hand-written declarations against
# the Nim signatures they stand for: C linkage matches by name alone, so
# a header that misstates a parameter type still compiles and links.
# `nim c --header:` emits a prototype per export straight from the Nim
# side; --compileOnly stops before the C compiler, so this costs a Nim
# pass and no link.
lint-c-header-types:
    @echo "Running H20 C-header type cross-check..."
    @rm -rf /tmp/jmap_c_header_emit
    @nim c --compileOnly {{ lib_flags }} \
      --header:jmap_emitted.h --nimcache:/tmp/jmap_c_header_emit \
      --hints:off --warnings:off src/jmap_client.nim
    nim r --hints:off --warnings:off tests/lint/h20_c_header_types.nim \
      /tmp/jmap_c_header_emit/jmap_emitted.h
    @echo "H20 C-header type cross-check passed"

# Compile the compile-time defect audits. Each parses a copy of the tree
# inside a macro, so it cannot join testament's megatest and is skip-listed
# for `just test` — leaving them outside every gate that runs on a push.
# An audit only reports through the compile it never gets is silent, not
# loud, so being unrun and being green look identical from outside.
lint-defect-audits:
    #!/usr/bin/env bash
    set -euo pipefail
    shopt -s inherit_errexit
    echo "Compiling the defect audits..."
    out=$(mktemp -d)
    trap 'rm -rf "$out"' EXIT
    for audit in tffi_panic_surface traw_index_audit tno_asserts_in_src \
        tmail_e_reexport; do
        nim c --hints:off --warnings:off \
            -o:"$out/$audit" "tests/compliance/$audit.nim"
    done
    echo "Defect audits passed"

# Static analysis with nimalyzer
analyse:
    @echo "Running static analysis..."
    nimalyzer nimalyzer.cfg
    @echo "Static analysis passed"

# Alias for analyse (American English spelling)
analyze: analyse

# Run all code quality checks
check: fmt-check lint-nim-version lint lint-isolated lint-style lint-defect-audits lint-internal-boundary lint-typed-builder-jsonnode lint-sealed-distinct lint-fallible-ctor-public-arm lint-h12-no-test-backdoors lint-module-paths lint-error-messages lint-public-api lint-type-shapes lint-c-header lint-c-header-snapshot lint-c-header-types lint-banned-imports lint-reader-modules analyse
    @echo "All quality checks passed"

# =============================================================================
# CI PIPELINE
# =============================================================================

# Check REUSE compliance (licensing)
reuse:
    @echo "Checking REUSE compliance..."
    reuse lint
    @echo "REUSE compliance check passed"

# Run full CI pipeline locally (mirrors .github/workflows/ci.yml). Fast
# gates and tests only: test-slow-decode, fuzz-ci, test-full and
# test-integration stay out, each with its own on-request workflow.
ci: reuse lint-nim-version fmt-check lint lint-isolated lint-style lint-defect-audits lint-internal-boundary lint-typed-builder-jsonnode lint-sealed-distinct lint-fallible-ctor-public-arm lint-h12-no-test-backdoors lint-module-paths lint-error-messages lint-public-api lint-type-shapes analyse build build-release test-c-unit (lint-binary "debug") (lint-binary "release") lint-version lint-c-header lint-c-header-snapshot lint-c-header-types lint-runtime-define lint-banned-imports lint-reader-modules lint-one-results (test-c "debug") (test-c "release") (test-c-hygiene "debug") (test-c-hygiene "release") (test-c-hooks "debug") (test-c-hooks "release") (test-c-flavour "debug") (test-c-flavour "release") (test-c-links "debug") (test-c-links "release") build-c-bench test
    @echo ""
    @echo "============================================"
    @echo "All CI checks passed!"
    @echo "============================================"

# =============================================================================
# DOCUMENTATION
# =============================================================================

# Generate HTML documentation
docs:
    @echo "Generating documentation..."
    nim doc --project --index:on --outdir:htmldocs src/jmap_client.nim
    @echo "Documentation generated: htmldocs/"

# =============================================================================
# CLEANUP
# =============================================================================

# Clean all build artifacts
clean:
    @echo "Cleaning build artifacts..."
    rm -rf bin/ htmldocs/ testresults/
    @# nimcache/ is a volume mount point in the devcontainer and cannot be
    @# removed there, so empty it instead.
    find nimcache -mindepth 1 -delete 2>/dev/null || true
    rm -f core.*
    rm -f testresults.html outputGotten.txt
    rm -f tests/megatest tests/megatest.nim
    find tests/ -name 'megatest' -type f -delete
    find tests/ -name 'megatest.nim' -type f -delete
    find tests/ -type f -executable -delete
    find src/ tests/ -name '*.out' -delete
    @echo "Clean complete"

# Deep clean (includes nimble cache)
clean-all: clean
    @echo "Deep cleaning..."
    rm -rf nimblecache/ nimbledeps/
    @echo "Deep clean complete"

# =============================================================================
# DEVELOPMENT HELPERS
# =============================================================================

# Watch for changes and rebuild
watch:
    @echo "Watching for changes... (Ctrl+C to stop)"
    @watchexec --exts nim --watch src/ -- just build

# Watch and run tests on change
watch-test:
    @echo "Watching for changes... (Ctrl+C to stop)"
    @watchexec --exts nim --watch src/ --watch tests/ -- just test

# =============================================================================
# JMAP TEST SERVERS (Stalwart 0.15.5, Apache James 3.9, Cyrus IMAP 3.12.2)
# =============================================================================
# --- Stalwart -----------------------------------------------------------------

# Start Stalwart JMAP server and seed test accounts
stalwart-up:
    docker compose -f .devcontainer/docker-compose.yml --profile stalwart up stalwart -d
    .devcontainer/scripts/seed-stalwart.sh

# Stop Stalwart JMAP server (leaves the dev container untouched)
stalwart-down:
    docker compose -f .devcontainer/docker-compose.yml rm -fs stalwart
    rm -f /tmp/stalwart-env.sh

# Tear down and recreate Stalwart with fresh data (leaves the dev container untouched)
stalwart-reset:
    docker compose -f .devcontainer/docker-compose.yml rm -fsv stalwart
    -docker volume rm jmap-client_jmc-stalwart-data
    just stalwart-up

# Show Stalwart container status
stalwart-status:
    docker compose -f .devcontainer/docker-compose.yml --profile stalwart ps

# Follow Stalwart container logs
stalwart-logs:
    docker compose -f .devcontainer/docker-compose.yml --profile stalwart logs -f stalwart

# --- Apache James -------------------------------------------------------------

# Start James JMAP server (memory image) and seed test accounts
james-up:
    .devcontainer/scripts/ensure-james-keystore.sh
    docker compose -f .devcontainer/docker-compose.yml --profile james build james
    docker compose -f .devcontainer/docker-compose.yml --profile james up james -d
    .devcontainer/scripts/seed-james.sh

# Stop James (memory image is ephemeral; data dies with the container).
# Anonymous volumes from the parent image survive ``rm -fs`` and would
# carry leftover state across re-creates — ``-v`` removes them too, so

# every ``james-up`` starts on a guaranteed-clean slate.
james-down:
    docker compose -f .devcontainer/docker-compose.yml rm -fsv james
    rm -f /tmp/james-env.sh

# Tear down and recreate James with fresh data
james-reset: james-down james-up

# Show James container status
james-status:
    docker compose -f .devcontainer/docker-compose.yml --profile james ps

# Follow James container logs
james-logs:
    docker compose -f .devcontainer/docker-compose.yml --profile james logs -f james

# --- Cyrus IMAP ---------------------------------------------------------------

# Start Cyrus JMAP server and seed test accounts
cyrus-up:
    docker compose -f .devcontainer/docker-compose.yml --profile cyrus up cyrus -d
    .devcontainer/scripts/seed-cyrus.sh

# Stop Cyrus JMAP server. Anonymous volumes from the parent image
# survive ``rm -fs`` and would carry leftover state across re-creates;

# ``-v`` removes them so every ``cyrus-up`` starts on a clean slate.
cyrus-down:
    docker compose -f .devcontainer/docker-compose.yml rm -fsv cyrus
    rm -f /tmp/cyrus-env.sh

# Tear down and recreate Cyrus with fresh data
cyrus-reset: cyrus-down cyrus-up

# Show Cyrus container status
cyrus-status:
    docker compose -f .devcontainer/docker-compose.yml --profile cyrus ps

# Follow Cyrus container logs
cyrus-logs:
    docker compose -f .devcontainer/docker-compose.yml --profile cyrus logs -f cyrus

# --- Universal compositions (configured targets) ------------------------------

# Start every configured JMAP target (Stalwart, James, Cyrus)
jmap-up: stalwart-up james-up cyrus-up

# Stop every configured JMAP target
jmap-down: stalwart-down james-down cyrus-down

# Tear down and recreate every configured target with fresh data.
# Delegates to the per-server `*-reset` recipes so Stalwart's persistent
# data volume is wiped (`stalwart-reset`) rather than preserved across the
# restart — otherwise account state (e.g. Identity records created by live
# tests) accumulates between runs and eventually trips server quotas.
jmap-reset: stalwart-reset james-reset cyrus-reset

# Show status of every configured target
jmap-status:
    docker compose -f .devcontainer/docker-compose.yml --profile stalwart --profile james --profile cyrus ps

# Follow logs from every configured target
jmap-logs:
    docker compose -f .devcontainer/docker-compose.yml --profile stalwart --profile james --profile cyrus logs -f

# --- Test recipes -------------------------------------------------------------
# Run live integration tests against every configured JMAP target
# (Stalwart, James, Cyrus). Requires 'just jmap-up' (or per-server
# variants). Not part of `ci`: it runs here or through the on-request
# .github/workflows/integration.yml. Each test iterates ``forEachLiveTarget(target):`` so a
# single testament invocation exercises every configured target;
# failures attribute to a specific server via the ``[stalwart]`` /
# ``[james]`` / ``[cyrus]`` suffix that ``mlive.assertOn`` injects

# into every assertion message.
test-integration:
    #!/usr/bin/env bash
    set -euo pipefail
    .devcontainer/scripts/require-live-targets.sh
    if [ -f /tmp/stalwart-env.sh ]; then . /tmp/stalwart-env.sh; fi
    if [ -f /tmp/james-env.sh ]; then . /tmp/james-env.sh; fi
    if [ -f /tmp/cyrus-env.sh ]; then . /tmp/cyrus-env.sh; fi
    testament pat "tests/integration/live/*_live.nim"

# Capture wire-payload fixtures from every configured JMAP target into
# ``tests/testdata/captured/``. Each test's ``captureIfRequested(client,
# "<name>-" & $target.kind)`` call writes
# ``<name>-stalwart.json`` / ``<name>-james.json`` / ``<name>-cyrus.json``
# depending on which targets are configured. Existing fixtures are
# preserved (``mcapture.nim``'s skip-if-exists guard); set

# ``JMAP_TEST_CAPTURE_FORCE=1`` to overwrite after a deliberate change.
capture-fixtures:
    #!/usr/bin/env bash
    set -euo pipefail
    .devcontainer/scripts/require-live-targets.sh
    if [ -f /tmp/stalwart-env.sh ]; then . /tmp/stalwart-env.sh; fi
    if [ -f /tmp/james-env.sh ]; then . /tmp/james-env.sh; fi
    if [ -f /tmp/cyrus-env.sh ]; then . /tmp/cyrus-env.sh; fi
    JMAP_TEST_CAPTURE=1 testament pat "tests/integration/live/*_live.nim"
    @echo "Captures written to tests/testdata/captured/"
    @echo "Review with 'git status' and stage with 'git add' before committing."

# =============================================================================
# REFERENCE SOURCES (.nim-reference/, git-ignored, fetched on demand)
# =============================================================================

ref_dir := ".nim-reference"

# Fetch all reference sources
fetch-refs: fetch-nim-ref fetch-jmap-refs

# Fetch Nim source (stdlib, compiler, docs) for read-only reference
fetch-nim-ref:
    #!/usr/bin/env bash
    set -euo pipefail
    shopt -s inherit_errexit

    readonly version="${NIM_VERSION:?NIM_VERSION not set — check mise.toml}"
    readonly dest="{{ ref_dir }}"
    readonly marker="${dest}/.version"
    readonly repo="https://github.com/nim-lang/Nim.git"

    if [[ -f "${marker}" && "$(<"${marker}")" == "${version}" ]]; then
        echo "Nim ${version} reference already present at ${dest}/"
        exit 0
    fi

    echo "Fetching Nim ${version} source..."
    rm -rf "${dest}"

    tmpdir="$(mktemp -d)"
    cleanup() { rm -rf "${tmpdir}"; }
    trap cleanup EXIT

    git clone --depth=1 --branch "v${version}" -- "${repo}" "${tmpdir}"
    rm -rf "${tmpdir}/.git"
    mv -- "${tmpdir}" "${dest}"

    echo "${version}" > "${marker}"
    echo "Nim reference source ready at ${dest}/"

# Remove all fetched reference sources
clean-refs: clean-jmap-refs
    #!/usr/bin/env bash
    set -euo pipefail
    readonly dest="{{ ref_dir }}"
    if [[ -d "${dest}" ]]; then
        rm -rf "${dest}"
        echo "Reference sources removed"
    else
        echo "Nothing to remove"
    fi

# Fetch or update JMAP client reference implementations for study
fetch-jmap-refs:
    #!/usr/bin/env bash
    set -euo pipefail
    shopt -s inherit_errexit

    readonly dest="${HOME}/jmap-clients"
    mkdir -p "${dest}"

    declare -A repos=(
        [stalwartlabs-jmap-client]="https://github.com/stalwartlabs/jmap-client.git"
        [rockorager-go-jmap]="https://github.com/rockorager/go-jmap.git"
        [lachlanhunt-jmap-kit]="https://github.com/lachlanhunt/jmap-kit.git"
        [iNPUTmice-jmap]="https://codeberg.org/iNPUTmice/jmap.git"
        [linagora-jmap-dart-client]="https://github.com/linagora/jmap-dart-client.git"
        [htunnicliff-jmap-jam]="https://github.com/htunnicliff/jmap-jam.git"
        [meli-meli]="https://github.com/meli/meli.git"
        [bulwarkmail-webmail]="https://github.com/bulwarkmail/webmail.git"
        [smkent-jmapc]="https://github.com/smkent/jmapc.git"
        [fastmail-JMAP-Tester]="https://github.com/fastmail/JMAP-Tester.git"
    )

    for dirname in "${!repos[@]}"; do
        if [[ -d "${dest}/${dirname}/.git" ]]; then
            echo "  Updating ${dirname}..."
            if ! git -C "${dest}/${dirname}" pull --ff-only 2>/dev/null; then
                echo "    (pull failed — re-cloning)"
                rm -rf "${dest}/${dirname}"
                git clone --depth=1 -- "${repos[${dirname}]}" "${dest}/${dirname}"
            fi
        else
            echo "  Cloning ${dirname}..."
            rm -rf "${dest}/${dirname}"
            git clone --depth=1 -- "${repos[${dirname}]}" "${dest}/${dirname}"
        fi
    done

    echo "JMAP client references ready at ${dest}/"

# Remove fetched JMAP client references
clean-jmap-refs:
    #!/usr/bin/env bash
    set -euo pipefail
    readonly dest="${HOME}/jmap-clients"
    if [[ -d "${dest}" ]]; then
        rm -rf "${dest}"
        echo "JMAP client references removed"
    else
        echo "Nothing to remove"
    fi
