# rules_lean and aeneas

This repository contains two Bazel modules for verifying Rust code with Lean 4.

| Module | Path | Purpose |
| --- | --- | --- |
| `rules_lean` | `/` | Lean toolchain, per-module Lean compilation, and Lake package fetching (Mathlib etc.) |
| `aeneas` | `/aeneas` | Aeneas and Charon toolchains, and rules that turn a `rust_library` into a compiled Lean library |

Together they replace this manual pipeline (taken from
[packed_ptr](https://github.com/ansg191/packed_ptr)):

```sh
charon cargo --preset=aeneas --start-from=crate::bits --dest-file=packed_ptr.llbc
aeneas -backend lean packed_ptr.llbc -dest proofs -subdir /PackedPtr/Code -namespace PackedPtr
cd proofs && lake build --wfail
```

With these modules, Bazel runs all three steps, caches each Lean module separately, and can check
that a committed copy of the generated Lean file is up to date.

## Quick start

[examples/packed_ptr](examples/packed_ptr) is a complete setup.

```sh
cd examples/packed_ptr

# Rust -> LLBC -> Lean, compared with the committed proofs/PackedPtr/Code/PackedPtr.lean
bazel test //proofs:code_diff_test

# Compile the generated code and the hand-written proofs against Aeneas and Mathlib
bazel test //proofs:proofs_test
```

## rules_lean

### Toolchain

```starlark
bazel_dep(name = "rules_lean", version = "0.0.0")

lean = use_extension("@rules_lean//lean:extensions.bzl", "lean")
lean.toolchain(version = "4.36.0")  # should match the project's lean-toolchain file
use_repo(lean, "lean_toolchains")

register_toolchains("@lean_toolchains//:all")
```

The extension downloads the official `lean-<version>-<platform>.tar.zst` archives from
[leanprover/lean4](https://github.com/leanprover/lean4/releases).

Checksums for known versions are in [lean/private/versions.json](lean/private/versions.json). To
add a version, run:

```sh
scripts/add_lean_version.py 4.37.0   # or `latest`
```

The script reads each archive's sha256 from the GitHub release API. For a one-off version you can
pass `lean.toolchain(sha256s = {...})` instead.

Supported platforms: `linux`, `linux_aarch64`, `darwin`, `darwin_aarch64`. Lean also publishes a
Windows build, but these rules don't use it yet: `lean_library` joins `LEAN_PATH` with `:` and
`lean_build_test` uses a shell script, and both would need Windows variants. Nothing has been
tested on Windows.

### `lean_library`

```starlark
load("@lean_imports//:imports.bzl", "LEAN_IMPORTS")
load("@rules_lean//lean:defs.bzl", "lean_library")

SCAN = LEAN_IMPORTS["proofs"]  # keyed by the scanned Bazel package

lean_library(
    name = "PackedPtr",
    srcs = glob(["**/*.lean"], exclude = ["lakefile.lean"]),
    imports = SCAN["imports"],    # module -> imported modules
    modules = SCAN["modules"],    # modules whose header starts with `module`
    warnings_as_errors = True,    # like `lake build --wfail`; also rejects `sorry`
    deps = ["@lake//:all"],
)
```

Each `.lean` file is compiled by its own action:

```
lean --setup X.setup.json -o X.olean -i X.ilean X.lean
```

The setup file lists the exact artifacts of every Bazel-built module the file imports. Prebuilt
packages are found through `LEAN_PATH`. Module names are the file path relative to the package
(minus `strip_prefix`), so `PackedPtr/Defs.lean` is `PackedPtr.Defs`.

`modules` is needed because files that use the Lean module system write four extra outputs
(`.olean.server`, `.olean.private`, `.ir.sig`, `.ir`), which Bazel must declare in advance.

### `lean_binary` and `lean_test`

```starlark
load("@rules_cc//cc:defs.bzl", "cc_library")
load("@rules_lean//lean:defs.bzl", "lean_binary", "lean_library", "lean_test")

cc_library(
    name = "ffi",            # implements an @[extern "my_add"] function
    srcs = ["ffi.c"],
    deps = ["@rules_lean//lean:runtime"],   # lean.h
)

lean_library(name = "greet", srcs = ["Greet.lean"], deps = [":ffi"])

lean_binary(
    name = "hello",
    srcs = ["Main.lean"],    # defines `main`
    imports = {"Main": ["Greet"]},
    deps = [":greet"],
)
```

Every Lean action also writes the module's C code (`lean -c`). That C is compiled and linked with
**Bazel's C/C++ toolchain**, whichever one resolves for the target platform, against the Lean
runtime (`libleanrt`, `libInit`, `libStd`, `libLean`, ...) taken from the Lean archive for the
**target** platform. So `--platforms` cross-compiles, and `cc_library` targets can be `deps` of
`lean_library` for FFI. The C compile only runs when something links the library, so proof-only
builds never invoke a C compiler, and they don't need a C/C++ toolchain registered at all.
`lean_test` is a `lean_binary` that passes when `main` exits
with 0.

The rules don't pick a C toolchain; register one. Tested:

| C/C++ toolchain | Host -> target | Result |
| --- | --- | --- |
| [hermetic-llvm](https://github.com/hermeticbuild/hermetic-llvm) `llvm` 0.8.27 | macOS arm64 -> macOS arm64 | runs |
| hermetic-llvm | macOS arm64 -> Linux x86_64, Linux aarch64 | runs in a Debian container |
| Xcode 27.2 clang via [apple_support](https://github.com/bazelbuild/apple_support) | macOS arm64 -> macOS arm64 | runs |
| gcc 12 + GNU ld, `rules_cc` autodetected | Linux aarch64 -> Linux aarch64 | runs, with `--@rules_lean//lean:bundled_libcxx` |

Things to know:

- **Lean's C++ runtime needs libc++.** hermetic-llvm and Xcode use libc++. With gcc (libstdc++),
  linking fails on `std::__1::...` symbols until you set `--@rules_lean//lean:bundled_libcxx`,
  which links the static libc++ shipped in Lean's Linux archives.
- **On macOS set `--macos_minimum_os=15.0`.** Lean's bundled `libgmp` and `libuv` are built for
  macOS 15. hermetic-llvm defaults to 14 and the linker warns.
- On macOS, the toolchain `rules_cc` autodetects can't be used (it registers nothing on Darwin).
  Use hermetic-llvm or `apple_support`.

**Calling Lean from C** works the other way round: a `lean_library` provides `CcInfo` (its
compiled C, the Lean runtime, and a generated header per module), so a `cc_binary` or `cc_test`
can list it in `deps` and call `@[export]` functions. Module `Foo.Bar` gets `Foo/Bar.h`, which
declares the module's `@[export]` functions and its initializer:

```c
#include "Export.h"   // generated for module `Export`

lean_initialize_runtime_module();
lean_object* res = initialize_Export(1);   // also initializes Export's imports
if (!lean_io_result_is_ok(res)) { lean_io_result_show_error(res); return 1; }
lean_dec_ref(res);
lean_io_mark_end_initialization();

uint32_t x = rules_lean_test_fib(10);
```

The header skips names starting with `l_` or `lp_`, which is Lean's own name mangling, so give
`@[export]` functions names that don't start that way.

See `tests/native/reverse_ffi_test.c`.

**Prebuilt Lake packages link too.** Lake writes each module's C next to its oleans
(`.lake/build/ir`), and the Mathlib cache and `source_build` packages ship it, so each
`@lake//:<package>` target compiles those C files when a `lean_binary` links it. Each package
depends on the packages its own `lake-manifest.json` lists, so `deps = ["@lake//:aesop"]` also
links Batteries. A package without C files fails at analysis time with an error saying so.

The C files of a package compile as one unit, not per module: a binary that links Mathlib
compiles all ~8,700 of its C files once (cached after that), even if it imports one module.

### `lean.imports`

Bazel needs the module dependency graph at analysis time, when Starlark cannot read source files.
`lean.imports` is a repository rule that parses the header of every `.lean` file under a
directory and writes the graph to `imports.bzl`:

```starlark
lean.imports(
    name = "lean_imports",
    roots = ["//proofs:BUILD.bazel"],  # scans everything under proofs/
)
use_repo(lean, "lean_imports")
```

The repository is refreshed when a scanned file changes. If an import is missed, compilation
fails with an unknown-module error rather than producing a wrong result. Hidden directories
(such as `.lake`) and `bazel-*` are skipped.

### Lake packages

```starlark
lean.lake_packages(
    name = "lake",
    lakefile = "//proofs:lakefile.lean",
    manifest = "//proofs:lake-manifest.json",
    lean_toolchain = "//proofs:lean-toolchain",  # checked against lean.toolchain()
    check_imports = ["Aeneas"],                  # compiled once at fetch time as a smoke test
)
use_repo(lean, "lake")
```

The repository rule runs the Bazel-downloaded `lake` (not elan's) on a copy of the lakefile and
manifest:

1. `lake env true` clones each package at its manifest revision.
2. If Mathlib is a dependency, `lake exe cache get` downloads its prebuilt oleans, which also
   cover Batteries, Aesop, Qq, ProofWidgets and the other Mathlib dependencies.
3. Archives given with `lean.lake_prebuilt` are unpacked into their package's `.lake/build`.
4. A package that still has no oleans is an error, unless it is listed in `source_build`, in
   which case it is built with `lake build`.

Each package is exposed as a `lean_prebuilt_library` named after it (`@lake//:mathlib`,
`@lake//:aeneas`, ...), and `@lake//:all` groups them. Files are passed to actions one by one,
never as a directory; see [Remote execution and caching](#remote-execution-and-caching).

Caveats:

- This repository rule is not hermetic. It needs network access, and `git` and `curl` on the host.
- Git revisions are pinned by the manifest, but the Mathlib cache is keyed by source hashes, not
  by a checksum that Bazel verifies.
- The Mathlib cache directory (`~/.cache/mathlib`, or `MATHLIB_CACHE_DIR`) is shared with normal
  Lake builds.
- The full Mathlib checkout and cache take about 7 GB. `cache_roots` limits the download to the
  import closure of the listed Mathlib modules.
- Only `git` packages are supported. A manifest with a `path` package fails at fetch time.
- Packages that end up with no oleans (for example `Cli`, which only Mathlib's executables use)
  are left out with a warning. Importing one fails with an unknown-module error.

### Remote execution and caching

Every input is a file Bazel hashes: the toolchain's oleans and shared libraries, and each Lake
package's `.olean`, `.olean.server`, `.olean.private`, `.ir` and `.ir.sig` (globbed in the
generated BUILD files). No action takes a directory. A directory input would be a problem twice
over: Bazel doesn't track the files inside it, so edits go unnoticed, and remote execution
can't send it to a worker. Cache keys don't depend on the machine or the output base, so one
machine's results are cache hits on another.

Checked with two setups:

- **Remote cache.** Run both suites against a
  [bazel-remote](https://github.com/buchgr/bazel-remote) cache, then again from a fresh
  `--output_base` at a different path. Every build action of the second run was a cache hit
  (380 root, 384 example). Only the tests ran again, because they were run with
  `--nocache_test_results`.
- **Remote execution.** Run every action, tests included, on a local NativeLink worker. It's a
  Linux arm64 container that sees only the uploaded inputs:
  [tests/remote](tests/remote/README.md), `--config=rbe-local`. Both suites pass this way,
  including Charon, Aeneas, Mathlib imports and linking Aesop's C code. A rerun from a fresh
  output base was 934 of 934 cache hits (root) and 3,810 of 3,810 (example). CI runs this, plus the
  fresh-output-base check, on `ubuntu-26.04-arm`.

The cost is input count. An action that imports Mathlib has about 60,000 inputs: 43,655 Mathlib
files and 12,948 toolchain files. Bazel uploads each blob once and caches the input tree, so
this costs bandwidth only the first time, but every action still has to send the input tree.
Trimming inputs to each module's import closure is future work.

Lake packages are fetched on the host and the same files are sent to a worker of any OS:
oleans are platform independent.

## aeneas

```starlark
bazel_dep(name = "aeneas", version = "0.0.0")

aeneas = use_extension("@aeneas//aeneas:extensions.bzl", "aeneas")
aeneas.release(
    tag = "nightly-2026.11.27-0c19cd5",
    lake_manifest = "//proofs:lake-manifest.json",  # must pin aeneas at the same commit
)
use_repo(aeneas, "aeneas_lean_build")

lean.lake_prebuilt(
    repo = "lake",
    package = "aeneas",
    archive = "@aeneas_lean_build//:lean-build.tar.gz",
)
```

The `aeneas` module registers its own toolchains, including the Rust nightly Charon needs.

### Binaries

Aeneas publishes nightly pre-releases only. `aeneas.release` downloads `aeneas-<platform>.tar.gz`,
which contains `aeneas`, `charon` and `charon-driver` built from one commit. Known releases, with
their checksums, commit and Rust nightly, are in
[aeneas/aeneas/private/releases.json](aeneas/aeneas/private/releases.json).

| | |
| --- | --- |
| Default release | `nightly-2026.11.27-0c19cd5` |
| Rust nightly | `nightly-2026-11-25` |
| Platforms | `linux-x86_64`, `linux-aarch64`, `macos-aarch64` |
| Not supported | macOS x86_64 (no upstream build), Windows |

Building Aeneas and Charon from source is not supported yet. The binaries are provided through
`@aeneas//aeneas:toolchain_type`, so a from-source toolchain can be added later without changing
the rules.

### Version constraints

Four components have to match:

| Pair | Reason | Checked by |
| --- | --- | --- |
| Aeneas release and the `aeneas` rev in `lake-manifest.json` | Generated code uses the Lean library's API | `aeneas.release(lake_manifest = ...)`, at fetch time (full commit match) |
| `charon-driver` and the Rust nightly | `charon-driver` links `librustc_driver-<hash>` from that exact nightly | `charon_llbc`, at analysis time |
| Aeneas Lean library and the Lean version | Oleans only load in the Lean version that built them | `lean.lake_packages(lean_toolchain = ...)`, at fetch time |

To upgrade Aeneas:

```sh
# Adds the release to releases.json. --default also makes it the default release and
# points the Rust nightly in aeneas/MODULE.bazel at the one its Charon needs.
aeneas/scripts/add_release.py latest --default
```

The script reads everything from the GitHub API and downloads no tarballs: asset checksums, the
release's full commit, and the Rust nightly from Charon's `rust-toolchain` at the commit in
Aeneas' `charon-pin`. Then pin the lakefile's `aeneas` dependency to the commit the script prints,
run `lake update`, and update `lean.toolchain` if `lean-toolchain` changed.

### Rust toolchains

The crate builds with the stable Rust toolchain registered through
[rules_rs](https://github.com/hermeticbuild/rules_rs). The `aeneas` module registers a second
toolchain at the pinned nightly. It is selected only when
`@rules_rust//rust/toolchain/channel:channel` is `nightly`, which `charon_llbc` sets through a
transition. The crate and its dependencies are therefore rebuilt with the nightly for Charon only.
This is required because `--extern` rlibs must come from the same rustc that `charon-driver`
links against.

### `aeneas_lean_library`

```starlark
load("@aeneas//aeneas:defs.bzl", "aeneas_lean_library")

aeneas_lean_library(
    name = "code",
    crate = "//:packed_ptr",        # a rust_library
    start_from = ["crate::bits"],   # Charon --start-from
    subdir = "PackedPtr/Code",      # produces module PackedPtr.Code.PackedPtr
    namespace = "PackedPtr",
    lean_deps = ["@lake//:all"],    # must provide the Aeneas library
    committed = "PackedPtr/Code/PackedPtr.lean",  # optional; adds :code_diff_test
)
```

**Split files and opaque definitions.** With `split_files = True` Aeneas writes `Types.lean` and
`Funs.lean`. Items listed in `opaque` (Charon `--opaque`) are not translated: the generated code
imports `TypesExternal` / `FunsExternal`, which you write and pass in:

```starlark
aeneas_lean_library(
    name = "code",
    crate = ":features",
    subdir = "Features/Code",
    split_files = True,
    opaque = ["crate::checksum", "crate::Handle"],
    types_external = "TypesExternal.lean",   # module Features.Code.TypesExternal
    funs_external = "FunsExternal.lean",     # module Features.Code.FunsExternal
    lean_deps = ["@lake//:all"],
)
```

Start each file from the template Aeneas generates: when a file is needed but not passed, the
build fails and prints the template. It also fails when one is passed but nothing opaque of that
kind is left. The files must be Lean module-system files (start with `module`), like the
templates. `committed` takes a list in split mode, matched by file name.

The build also fails when Aeneas could only translate part of the crate. Aeneas itself exits 0
in that case and writes a partial file.

**Build scripts.** A `cargo_build_script` in the crate's `deps` reaches Charon the same way it
reaches rustc: `OUT_DIR`, `cargo:rustc-env` and `cargo:rustc-cfg` / flags.

The macro combines three rules, which can also be used directly:

| Rule | Runs | Output |
| --- | --- | --- |
| `charon_llbc` | `charon rustc --preset=aeneas -- <the crate's rustc args>` | `<crate>.llbc` |
| `aeneas_lean` | `aeneas -backend lean <llbc> -subdir ... -namespace ...` | `<name>/<subdir>/<CamelCase(crate)>.lean` |
| `lean_library` | `lean` | oleans |

If the generated file is also committed, exclude it from the hand-written `lean_library`'s glob;
otherwise two sources map to the same module name.

`charon_llbc` passes `--sysroot=default` to Charon. Charon's default builds a MIR standard
library with `cargo miri setup`, which needs network access and cannot run in the sandbox. For
packed_ptr the output is identical with either setting.

## Tests

```sh
bazel test //...                          # rules_lean, from the repo root
cd examples/packed_ptr && bazel test //...  # full Rust -> Lean pipeline incl. Mathlib

# Both, with every action on a local remote-execution worker (tests/remote/README.md)
bazel test //... --config=rbe-local
```

| Target | Covers |
| --- | --- |
| `//tests/basic:basic_test` | `lean_library` on plain and module-system files, with intra-library imports |
| `//tests/native:hello_test` | `lean_binary`/`lean_test`: Std, the runtime, and an `@[extern]` C function from a `cc_library`, built with hermetic-llvm |
| `//tests/native:reverse_ffi_test` | A `cc_test` calling `@[export]` Lean functions (numbers, strings, Std, a module `initialize`) |
| `//tests/lake:lake_test` | `lean.lake_packages` end to end on a small project: clone, `source_build`, `check_imports`, the `lean-toolchain` check, and importing the package from a Bazel-built module |
| `//tests/unit:imports_test` | The `lean.imports` header parser (comments, `module`, `public`/`meta`/`all` imports, «» names) |
| `//tests/unit:lake_repo_test` | Manifest layout and `lean-toolchain` checks used by `lean.lake_packages` |
| `//tests/lake/cli_binary:cli_binary_test` | A `lean_test` using the prebuilt `Cli` Lake package, linked from Lake's C |
| `examples/packed_ptr //proofs:code_diff_test` | Charon and Aeneas output matches the committed generated file |
| `examples/packed_ptr //proofs:proofs_test` | Generated code and proofs compile against Aeneas and Mathlib, including `lean.lake_prebuilt` and the Mathlib cache |
| `examples/packed_ptr //features:features_test` | A crate with a build script (`OUT_DIR` code, `rustc-cfg`, `rustc-env`) through `split_files` with hand-written `TypesExternal`/`FunsExternal`; Lean theorems check the build-script values |
| `examples/packed_ptr //native:native_test` | A `lean_test` linking Aesop and Batteries from the Mathlib cache's C files |

CI (`.github/workflows/ci.yml`) runs both suites on `ubuntu-26.04`, `ubuntu-26.04-arm`,
`macos-26` and `xcode-27`. It also cross-compiles `//tests/native:hello` on macOS and runs it on
both Linux runners, and runs the native tests with Xcode's toolchain (`macos-26`, `xcode-27`)
and with gcc and GNU ld (`ubuntu-26.04`). The `remote` job runs both suites under remote
execution and then checks that a rebuild from a fresh output base is all cache hits. Actions are pinned in `.github/workflows/actions.lock`
([gh-actions-lock](https://github.com/github/gh-actions-lock)); after changing a `uses:`, run
`gh actions-lock`. `verify-lockfile.yml` checks the lockfile on every PR and weekly.

`//tests/lake` uses `lean4-cli` rather than Mathlib so it stays small, but it still needs network
access the first time.

## Limitations and future work

- Not implemented: axiom audits, `leanchecker` replay, Windows, shared libraries
  (`lean_shared_library` / `precompileModules`).
- Lake packages with `extern_lib` C code (beyond Lean's own generated C) can't be linked.
- Aeneas `-gen-lib-entry` and decreases-clause templates are not supported by the macro.
- `AeneasMeta` is precompiled upstream (`precompileModules`). Its shared libraries are not
  loaded, so Lean interprets those tactics instead, which may be slower.
- The setup file lists every part of every transitive Bazel-built import. This could be trimmed
  by import level.
- Each Lean action gets every file of every prebuilt package it depends on (about 60,000 inputs
  for Mathlib), not just its import closure.
- From-source Aeneas: the likely approach is `dune build` with a checked-in `dune.lock` whose
  sources Bazel downloads by sha256. [obazl/rules_ocaml](https://github.com/obazl/rules_ocaml)
  was evaluated and rejected: its latest release (3.0.0.beta.1, March 2025) does not load on
  Bazel 8+ without a patch, and its opam integration runs outside Bazel. Building Charon from
  source would also need the `rustc-dev` component, which rules_rs does not fetch.

## License

`rules_lean` is MIT licensed ([LICENSE](LICENSE)). The `aeneas` module is Apache-2.0
([aeneas/LICENSE](aeneas/LICENSE)), matching upstream Aeneas and Charon.
