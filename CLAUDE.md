# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Three Bazel workspaces

| Module | Directory | Notes |
|---|---|---|
| `rules_lean` | `/` | The ruleset. Public API in `lean/`, implementation in `lean/private/`. |
| `aeneas` | `aeneas/` | Depends on `rules_lean` via `local_path_override`. Has no tests of its own; it is only exercised through the example. Labels are `@aeneas//aeneas:...`. |
| `packed_ptr_example` | `examples/packed_ptr/` | Depends on both of the above. Pulls Mathlib. |

Root `.bazelignore` excludes `aeneas` and `examples`, so root `//...` never sees them. `cd` into the workspace before running `bazel` there.

## Testing

- Root suite: `bazel test //... --test_output=errors`
- Single test: `bazel test //tests/basic:basic_test`
- Verify changes with the root suite only. Do not run `bazel test //...` in `examples/packed_ptr` unless asked: it fetches Mathlib (about 11 GB per output base) and is slow. CI covers it. If a change touches `aeneas/` or `lean/private/lake_repo.bzl`, say that the example suite was not run locally.
- Do not use a fresh `--output_base` for the example; each one unpacks another Mathlib copy.
- Unit tests for pure Starlark helpers (header parsing, manifest layout, `lean-toolchain` checks) live in `tests/unit` and use skylib `unittest`. Add cases there when changing those helpers.
- The remote-execution job (`--config=rbe-local`, see `tests/remote/README.md`) fails if any action misses the remote cache from a fresh output base.

## Lint

Lint is driven by `.pre-commit-config.yaml` (buildifier format and lint with a few warnings disabled on purpose, actionlint for the GitHub workflows, shellcheck for the wrapper scripts, plus file-hygiene checks). The same config runs in three places: on `git commit` (after `pre-commit install`), in CI's `lint` job, and in a Claude hook after every file edit, which auto-fixes what it can and reports the rest.

- Check everything: `SKIP=no-commit-to-branch pre-commit run --all-files`
- The `no-commit-to-branch` hook rejects commits on `main`; create a branch first.
- Generated files are listed under `exclude:` in the config. Add new ones there.
- Add new linters as hooks in `.pre-commit-config.yaml`, not as separate CI steps.
- Do not bypass it with `git commit --no-verify`. Fix the warning, or disable it in the config with a comment saying why.

## Invariants

- No tree artifacts (directory inputs/outputs). Every olean, toolchain file and Lake package file is an individually declared file. Remote caching depends on this.
- Action cache keys must not depend on the machine or absolute paths.
- Proof-only builds must not need a C/C++ toolchain. Keep `use_cc_toolchain(mandatory = False)` and keep C compilation off the common path.
- `_RUNTIME_LIBS` in `lean/private/toolchain_repo.bzl` is ordered dependents-first for GNU ld. Do not reorder.
- `lean/private/BUILD.bazel` is public on purpose: generated repos load from it.
- Wrapper scripts are POSIX `/bin/sh` exposed through `filegroup`, to avoid a `rules_shell` dependency.
- Starlark has no `while` or recursion; the codebase uses `for _ in range(1 << 20)` with an explicit stack.

## Keep in sync by hand

- `.bazelversion` in all three workspaces.
- `llvm` and `rules_rs` versions across the `MODULE.bazel` files.
- The `rbe-local` block, duplicated in the root and `examples/packed_ptr` `.bazelrc`.
- README tables (tests, tested toolchains, default Aeneas release) and code snippets.
- All three `MODULE.bazel.lock` files: after any dependency or module-extension change, re-lock every workspace (`/relock`) and commit the results.
- Lean and Aeneas version pins are spread over many files. Use `/bump-lean` and `/bump-aeneas`.

## Generated files (do not hand-edit)

- `examples/packed_ptr/proofs/PackedPtr/Code/PackedPtr.lean` is Aeneas output, committed for `//proofs:code_diff_test`. When it is stale the test prints the `cp $(bazel cquery ...)` command that regenerates it.
- `.github/workflows/actions.lock`: run `gh actions-lock` after changing any `uses:` line.

## Dependabot

`.github/dependabot.yml` opens one grouped PR a month for each of: GitHub Actions `uses:` pins, pre-commit hook `rev:` pins, and the base image in `tests/remote/Dockerfile`.

- An Actions PR should already contain the matching `actions.lock` change. If `verify-lockfile` fails on it, check out the PR branch, run `gh actions-lock`, commit and push.
- Bazel modules are not covered: Dependabot re-locks one workspace at a time and cannot keep the three lockfiles and the shared `llvm` / `rules_rs` versions consistent. Bump them by hand and run `/relock`.
- The NativeLink image is ignored: its Nix store path in the Dockerfile has to change with the tag.
- Lean, Aeneas and Rust toolchain pins stay manual (`/bump-lean`, `/bump-aeneas`).

## Git

- Work on a branch and open a PR against `main`; do not commit to `main` directly.
- Commit subjects are short and imperative with no trailing period, with an optional area prefix (`CI: free disk space for the Mathlib jobs`). No Conventional Commits. The body explains why, wrapped at about 72 columns.
