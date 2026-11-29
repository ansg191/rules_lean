#!/bin/sh
# Runs `charon rustc` with the Rust nightly from Bazel instead of rustup.
# Env (exec-root relative): CHARON, CHARON_RUSTC_DIR, CHARON_LIB_DIR, and optionally the
# crate's build-script outputs CHARON_BUILD_OUT_DIR, CHARON_BUILD_ENV_FILE,
# CHARON_BUILD_FLAGS_FILE (files with `${pwd}` placeholders, as rules_rust writes them).
set -eu
root="$PWD"
export CHARON_TOOLCHAIN_IS_IN_PATH=1
export PATH="$root/$CHARON_RUSTC_DIR:/usr/bin:/bin"
# Release binaries have no rpath to the Rust sysroot.
export DYLD_LIBRARY_PATH="$root/$CHARON_LIB_DIR"
export LD_LIBRARY_PATH="$root/$CHARON_LIB_DIR"
tmp="${TMPDIR:-/tmp}"
export HOME="$tmp"
export CHARON_CACHE_DIR="$tmp/charon-cache"

# Replaces ${pwd} with the exec root on stdin.
subst() { awk -v pwd="$root" '{ gsub(/\$\{pwd\}/, pwd); print }'; }

if [ -n "${CHARON_BUILD_OUT_DIR:-}" ]; then
  export OUT_DIR="$root/$CHARON_BUILD_OUT_DIR"
fi
if [ -n "${CHARON_BUILD_ENV_FILE:-}" ]; then
  # KEY=VALUE per line, from `cargo:rustc-env`.
  while IFS= read -r line; do
    [ -n "$line" ] && export "${line%%=*}=${line#*=}"
  done <<ENV
$(subst < "$root/$CHARON_BUILD_ENV_FILE")
ENV
fi
if [ -n "${CHARON_BUILD_FLAGS_FILE:-}" ]; then
  # One rustc argument per line (`--cfg=...`, `-L...`); appended after the other rustc args.
  while IFS= read -r arg; do
    [ -n "$arg" ] && set -- "$@" "$arg"
  done <<FLAGS
$(subst < "$root/$CHARON_BUILD_FLAGS_FILE")
FLAGS
fi
exec "$root/$CHARON" rustc "$@"
