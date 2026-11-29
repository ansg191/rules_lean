---
name: bump-aeneas
description: Bump the default Aeneas release (releases.json, Rust nightly, example MODULE tag, lakefile and manifest rev, README, committed generated Lean).
disable-model-invocation: true
---

Bump Aeneas to `$ARGUMENTS` (a release tag such as `nightly-2026.11.27-0c19cd5`, or `latest`; default to `latest` if empty).

`aeneas/scripts/add_release.py --default` only updates `aeneas/aeneas/private/releases.json` and the Rust nightly in `aeneas/MODULE.bazel`. Everything else below is manual, and the rules cross-check it: `aeneas.release(lake_manifest = ...)` requires the manifest's `aeneas` rev to equal the release's full commit, and `charon_llbc` fails at analysis if the Rust nightly does not match.

1. Record the current values from `aeneas/aeneas/private/releases.json`: `default` tag, its `commit`, and `rust_nightly`. Call them OLD_TAG, OLD_COMMIT, OLD_NIGHTLY.
2. Add the release (needs an authenticated `gh`):
   ```sh
   aeneas/scripts/add_release.py $ARGUMENTS --default
   ```
   Note the tag, full commit and Rust nightly it prints. Call them NEW_TAG, NEW_COMMIT, NEW_NIGHTLY.
3. Update the places the script does not touch. Grep for OLD_TAG, OLD_COMMIT and OLD_NIGHTLY (excluding `.git`, `bazel-*`, `.lake` and `MODULE.bazel.lock`) to confirm nothing is missed:
   - `examples/packed_ptr/MODULE.bazel`: `aeneas.release(tag = ...)`
   - `examples/packed_ptr/proofs/lakefile.lean`: the `aeneas` dependency rev, set to NEW_COMMIT
   - `README.md`: the `tag = ...` snippet and the default release / Rust nightly table
4. In `examples/packed_ptr/proofs`, run `lake update`. This rewrites `lake-manifest.json` and may rewrite `lean-toolchain` (Aeneas and Mathlib dictate the Lean version).
5. If `lean-toolchain` changed, the Lean toolchain must change with it: stop and tell the user to run `/bump-lean <that version>`, since `lean.toolchain` in the root `MODULE.bazel` is what the example inherits.
6. Run `/relock`.
7. Run the root suite: `bazel test //... --test_output=errors`.
8. The committed `examples/packed_ptr/proofs/PackedPtr/Code/PackedPtr.lean` is Aeneas output and probably changes with a new release. Verifying it means building in `examples/packed_ptr`, which fetches Mathlib (about 11 GB, slow). Ask before doing so. If the user agrees:
   ```sh
   cd examples/packed_ptr && bazel test //proofs:code_diff_test --test_output=errors
   ```
   If it fails as stale, run the `cp $(bazel cquery ...)` command the test prints, then run `bazel test //... --test_output=errors` there to check the hand-written proofs still hold against the new generated code. Never hand-edit the generated file.
9. Summarize the files changed, whether the example suite was run, and anything left for the user. Do not commit unless asked.
