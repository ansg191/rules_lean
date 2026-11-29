"""Providers for rules_lean."""

LeanToolchainInfo = provider(
    doc = "A Lean toolchain: the compiler, lake, and the bundled standard library.",
    fields = {
        "lean": "File: the `lean` executable.",
        "lake": "File: the `lake` executable.",
        "leanc": "File: the `leanc` executable.",
        "files": "depset[File]: everything an action running `lean` needs as inputs, file by file " +
                 "(no directory inputs, so remote caching and execution see every file).",
        "stdlib_path": "string: exec-root relative path of `lib/lean` (oleans of Init/Std/Lean/Lake).",
        "version": "string: the Lean version, e.g. `4.36.0`.",
    },
)

LeanInfo = provider(
    doc = "Compiled Lean modules.",
    fields = {
        "modules": "depset[struct]: transitive modules; struct(name, olean, server, private, ir_sig, ir, ilean). " +
                   "server/private/ir_sig/ir are None for files that do not use the `module` keyword.",
        "files": "depset[File]: every artifact an importer needs as an action input, including the " +
                 "individual files of prebuilt packages.",
        "lean_path": "depset[string]: exec-root relative directories of prebuilt oleans, each a " +
                     "LEAN_PATH entry. Their files are in `files`.",
        "no_native": "depset[string]: prebuilt packages (labels) whose modules have no C code, so " +
                     "can't be linked into a lean_binary.",
    },
)
