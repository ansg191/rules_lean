"""Public API of the aeneas module."""

load("@rules_lean//lean:defs.bzl", "lean_library")
load("//aeneas/private:aeneas_lean.bzl", "aeneas_lean_files", _aeneas_lean = "aeneas_lean", _generated_diff_test = "generated_diff_test")
load("//aeneas/private:charon.bzl", _charon_llbc = "charon_llbc")
load("//aeneas/private:providers.bzl", _AeneasToolchainInfo = "AeneasToolchainInfo")

AeneasToolchainInfo = _AeneasToolchainInfo
aeneas_lean = _aeneas_lean
charon_llbc = _charon_llbc
generated_diff_test = _generated_diff_test

def _label_name(label):
    return label.split(":")[-1] if ":" in label else label.split("/")[-1]

def aeneas_lean_library(
        name,
        crate,
        subdir,
        lean_deps,
        crate_name = None,
        namespace = None,
        start_from = [],
        opaque = [],
        charon_args = [],
        aeneas_args = [],
        split_files = False,
        types_external = None,
        funs_external = None,
        committed = None,
        warnings_as_errors = False,
        **kwargs):
    """Rust crate -> Charon -> Aeneas -> compiled Lean library.

    Creates:
      <name>_llbc   the crate's LLBC
      <name>_gen    the generated `.lean` files
      <name>        a lean_library compiling them. Modules are `<subdir as dots>.<File>`:
                    `<CamelCase(crate)>`, or with split_files `Types` and `Funs` (plus
                    `TypesExternal` / `FunsExternal` when given)
      <name>_diff_test  if `committed` is set: fails when those checked-in copies are stale

    Args:
      name: Name of the lean_library.
      crate: The `rust_library` to translate.
      subdir: Directory of the generated file under the Lean root, e.g. `PackedPtr/Code`.
      lean_deps: Lean libraries the generated code imports; must provide `Aeneas`.
      crate_name: The crate's name, if it differs from the label name; names the output file.
      namespace: Lean namespace of the generated definitions.
      start_from: Charon `--start-from` items.
      opaque: Charon `--opaque` items: translated as external, so their Lean definitions come
        from `types_external` / `funs_external`.
      charon_args: Extra Charon options.
      aeneas_args: Extra Aeneas options.
      split_files: Pass Aeneas `-split-files` (Types.lean and Funs.lean).
      types_external: With split_files, your `TypesExternal.lean` for opaque types.
      funs_external: With split_files, your `FunsExternal.lean` for opaque functions.
      committed: Checked-in copies of generated files (one label or a list) to keep in sync,
        matched by file name.
      warnings_as_errors: Passed to lean_library.
      **kwargs: Common attributes (visibility, tags, ...).
    """
    llbc_name = crate_name or _label_name(crate).replace("-", "_")
    _charon_llbc(
        name = name + "_llbc",
        crate = crate,
        out = llbc_name + ".llbc",
        start_from = start_from,
        opaque = opaque,
        charon_args = charon_args,
        **kwargs
    )
    _aeneas_lean(
        name = name + "_gen",
        llbc = name + "_llbc",
        subdir = subdir,
        namespace = namespace,
        split_files = split_files,
        types_external = types_external,
        funs_external = funs_external,
        aeneas_args = aeneas_args,
        **kwargs
    )

    # Aeneas output always uses the Lean module system, and so must the external files.
    prefix = subdir.strip("/").replace("/", ".") + "."
    files = aeneas_lean_files(llbc_name, split_files, types_external, funs_external)
    lean_library(
        name = name,
        srcs = [name + "_gen"],
        strip_prefix = name + "_gen",
        modules = [prefix + f.name for f in files],
        imports = {prefix + f.name: [prefix + i for i in f.imports] for f in files},
        deps = lean_deps,
        warnings_as_errors = warnings_as_errors,
        **kwargs
    )
    if committed:
        _generated_diff_test(
            name = name + "_diff_test",
            generated = name + "_gen",
            committed = [committed] if type(committed) == "string" else committed,
            **kwargs
        )
