#!/bin/sh
# Runs `aeneas -backend lean` into a scratch directory, checks what it wrote, and copies the
# declared outputs into place.
#
# Env (exec-root relative paths):
#   AENEAS            the aeneas binary
#   AENEAS_OUT        directory the outputs go to (<subdir> already appended)
#   AENEAS_SUBDIR     the -subdir value, without slashes
#   AENEAS_FILES      space-separated generated file names to copy, e.g. "Types.lean Funs.lean"
#   AENEAS_EXTERNALS  space-separated Kind=path pairs for user-written external files,
#                     e.g. "FunsExternal=proofs/FunsExternal.lean"
# Arguments: aeneas arguments, without -dest.
set -eu
root="$PWD"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/aeneas.XXXXXX")
log="$tmp.log"
if ! "$root/$AENEAS" "$@" -dest "$tmp" >"$log" 2>&1; then
  cat "$log" >&2
  exit 1
fi
# Aeneas exits 0 when it could only translate part of the crate; don't pass that on.
if grep -q "Generated the partial file" "$log"; then
  cat "$log" >&2
  echo >&2 "aeneas: some definitions could not be translated (see the errors above)."
  exit 1
fi

gen="$tmp/$AENEAS_SUBDIR"
mkdir -p "$root/$AENEAS_OUT"
status=0

has_external() {
  for pair in ${AENEAS_EXTERNALS:-}; do
    [ "${pair%%=*}" = "$1" ] && return 0
  done
  return 1
}

attr_for() {
  case "$1" in
    TypesExternal) echo types_external ;;
    FunsExternal) echo funs_external ;;
  esac
}

# Opaque definitions make Aeneas write a template and import a module the user writes.
for kind in TypesExternal FunsExternal; do
  template="$gen/${kind}_Template.lean"
  if [ -f "$template" ] && ! has_external "$kind"; then
    echo >&2 "aeneas: the crate has external (opaque) definitions, so the generated code imports"
    echo >&2 "  $kind. Save the template below as $kind.lean, fill in the definitions, and pass it"
    echo >&2 "  as $(attr_for "$kind") = \"$kind.lean\"."
    echo >&2 "----- ${kind}_Template.lean"
    cat "$template" >&2
    echo >&2 "-----"
    status=1
  elif [ ! -f "$template" ] && has_external "$kind"; then
    echo >&2 "aeneas: $(attr_for "$kind") is set, but the crate has no external definitions of that"
    echo >&2 "  kind any more, so nothing imports $kind. Remove the attribute."
    status=1
  fi
done
[ "$status" = 0 ] || exit 1

for f in $AENEAS_FILES; do
  if [ ! -f "$gen/$f" ]; then
    echo >&2 "aeneas: expected to generate $f, but it wrote:"
    (cd "$tmp" && find . -type f) >&2
    exit 1
  fi
  cp "$gen/$f" "$root/$AENEAS_OUT/$f"
done
for pair in ${AENEAS_EXTERNALS:-}; do
  cp "$root/${pair#*=}" "$root/$AENEAS_OUT/${pair%%=*}.lean"
done
rm -rf "$tmp" "$log"
