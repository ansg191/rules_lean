---
name: bump-lean
description: Bump the Lean toolchain version across the repo (versions.json checksums, lean.toolchain, lean-toolchain files, Lake pins, README).
disable-model-invocation: true
---

Bump Lean to `$ARGUMENTS` (a version such as `4.37.0`, or `latest`; default to `latest` if empty).

The Lean version is pinned in several places that must agree. `lean.lake_packages(lean_toolchain = ...)` fails at fetch time unless the `lean-toolchain` file matches `lean.toolchain(version = ...)` exactly, suffix included: `v4.37.0-rc1` only matches version `4.37.0-rc1`, not `4.37.0`.

1. Find the current version: `grep -n 'lean.toolchain' MODULE.bazel`. Call it OLD.
2. Add checksums (needs an authenticated `gh`):
   ```sh
   scripts/add_lean_version.py $ARGUMENTS
   ```
   Read the resolved version from the new key in `lean/private/versions.json`. Call it NEW.
3. Find every remaining pin, rather than trusting a fixed list:
   ```sh
   grep -rnI --exclude-dir=.git --exclude-dir=.lake --exclude=MODULE.bazel.lock "OLD" . | grep -v '/bazel-'
   ```
   Update these to NEW:
   - `MODULE.bazel`: `lean.toolchain(version = ...)`
   - `tests/lake/lean-toolchain` and `examples/packed_ptr/proofs/lean-toolchain`
   - `tests/lake/lakefile.lean`: the `lean4-cli` tag, if a matching `vNEW` tag exists upstream (check with `gh api repos/leanprover/lean4-cli/git/ref/tags/vNEW`). If it does not, stop and ask.
   - `README.md` snippets and the tested-toolchains table

   Leave these alone: the doc-string examples in `lean/extensions.bzl`, `lean/private/providers.bzl`, `lean/private/lake_repo.bzl`, and the fixtures in `tests/unit/lake_repo_test.bzl`. They are illustrative, not pins.
4. Refresh the Lake manifests with `lake update` in `tests/lake`. Check the diff of `lake-manifest.json` is limited to the expected revisions.
5. `examples/packed_ptr/proofs` depends on Aeneas' Lean library and Mathlib, which only build against the Lean version they were written for. Changing its `lean-toolchain` normally needs a matching Aeneas release, so check whether `/bump-aeneas` is needed and ask before running `lake update` there.
6. Run `/relock`.
7. Run the root suite: `bazel test //... --test_output=errors`. Do not run the example suite locally (Mathlib); say in the summary that CI will cover it.
8. Summarize the files changed and anything left for the user to decide. Do not commit unless asked.
