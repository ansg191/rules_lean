---
name: relock
description: Re-lock all three MODULE.bazel.lock files (root, aeneas/, examples/packed_ptr/). Use after changing any MODULE.bazel, bazel_dep version, .bazelversion, or module extension / repository rule implementation.
---

This repo has three Bazel workspaces, each with a committed `MODULE.bazel.lock`. The `aeneas` and `examples/packed_ptr` modules depend on the root through `local_path_override`, so a change at the root usually changes all three lockfiles.

Run from the repository root, in this order (dependencies first):

```sh
bazel mod deps --lockfile_mode=update
(cd aeneas && bazel mod deps --lockfile_mode=update)
(cd examples/packed_ptr && bazel mod deps --lockfile_mode=update)
```

Notes:

- Resolving `examples/packed_ptr` evaluates the `lean` and `aeneas` extensions, which may fetch repositories (the Lake repo there pulls Mathlib, several GB). If that fetch is not already cached and the change does not obviously need it, say so before running the third command.
- If a command fails, report the error. Do not delete a lockfile to get past it.
- Finish with `git status --short -- '*MODULE.bazel.lock'` and report which lockfiles changed. Include the changed lockfiles in the same commit as the change that caused them.
