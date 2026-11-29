"""`aeneas_lean`: runs Aeneas' Lean backend on an LLBC file."""

_AENEAS_TOOLCHAIN = "//aeneas:toolchain_type"

def camel_case(snake):
    """Aeneas names the Lean file after the LLBC file: `packed_ptr` -> `PackedPtr`."""
    return "".join([p[:1].upper() + p[1:] for p in snake.split("_") if p])

def aeneas_lean_files(llbc_stem, split_files, types_external, funs_external):
    """The Lean files (base names) an `aeneas_lean` target outputs, in dependency order.

    Returns a list of struct(name, imports): `name` without `.lean`, and the names of the
    other outputs it imports.
    """
    if not split_files:
        return [struct(name = camel_case(llbc_stem), imports = [])]
    files = []
    if types_external:
        files.append(struct(name = "TypesExternal", imports = []))
    files.append(struct(name = "Types", imports = ["TypesExternal"] if types_external else []))
    if funs_external:
        files.append(struct(name = "FunsExternal", imports = ["Types"]))
    files.append(struct(name = "Funs", imports = ["Types"] + (["FunsExternal"] if funs_external else [])))
    return files

def _aeneas_lean_impl(ctx):
    tc = ctx.toolchains[_AENEAS_TOOLCHAIN].aeneas
    llbc = ctx.file.llbc
    stem = llbc.basename[:-len(".llbc")]
    subdir = ctx.attr.subdir.strip("/")
    types_external = ctx.file.types_external
    funs_external = ctx.file.funs_external
    if (types_external or funs_external) and not ctx.attr.split_files:
        fail("types_external and funs_external need split_files = True")

    files = aeneas_lean_files(stem, ctx.attr.split_files, types_external, funs_external)
    if ctx.attr.out:
        if ctx.attr.split_files:
            fail("`out` only applies without split_files")
        files = [struct(name = ctx.attr.out[:-len(".lean")] if ctx.attr.out.endswith(".lean") else ctx.attr.out, imports = [])]

    # <name>/<subdir>/<File>.lean; lean_library strips `<name>/` to get the module names.
    prefix = "/".join([p for p in [ctx.label.name, subdir] if p])
    outs = [ctx.actions.declare_file(prefix + "/" + f.name + ".lean") for f in files]
    out_dir = outs[0].dirname
    externals = {"TypesExternal": types_external, "FunsExternal": funs_external}
    generated = [f.name + ".lean" for f in files if not (f.name in externals and externals[f.name])]

    args = ctx.actions.args()
    args.add_all(["-backend", "lean"])
    args.add(llbc)
    if subdir:
        args.add_all(["-subdir", "/" + subdir])
    if ctx.attr.namespace:
        args.add_all(["-namespace", ctx.attr.namespace])
    if ctx.attr.split_files:
        args.add("-split-files")
    args.add_all(ctx.attr.aeneas_args)

    ctx.actions.run(
        executable = ctx.executable._wrapper,
        arguments = [args],
        inputs = depset(
            [llbc, tc.aeneas] + [f for f in [types_external, funs_external] if f],
            transitive = [tc.files],
        ),
        outputs = outs,
        env = {
            "AENEAS": tc.aeneas.path,
            "AENEAS_OUT": out_dir,
            "AENEAS_SUBDIR": subdir,
            "AENEAS_FILES": " ".join(generated),
            "AENEAS_EXTERNALS": " ".join([k + "=" + f.path for k, f in externals.items() if f]),
        },
        mnemonic = "AeneasLean",
        progress_message = "Generating Lean from %{label}",
    )
    return [DefaultInfo(files = depset(outs))]

aeneas_lean = rule(
    implementation = _aeneas_lean_impl,
    doc = """Generates Lean from LLBC with `aeneas -backend lean`.

Outputs go under `<name>/<subdir>/`; build them with `lean_library(strip_prefix = "<name>")` so
their module names are `<subdir as dots>.<File>`:

- default: `<CamelCase(llbc)>.lean`
- `split_files`: `Types.lean` and `Funs.lean`. When the crate has opaque types or functions,
  the generated code also imports `TypesExternal` / `FunsExternal`, which you write (starting
  from the template Aeneas prints) and pass as `types_external` / `funs_external`; they are
  copied next to the generated files. The build fails, showing the template, when one is
  needed but missing, or passed but no longer needed.

The build also fails when Aeneas could only translate part of the crate.""",
    attrs = {
        "llbc": attr.label(mandatory = True, allow_single_file = [".llbc"]),
        "subdir": attr.string(doc = "Directory under the Lean root, e.g. `PackedPtr/Code`."),
        "namespace": attr.string(doc = "Lean namespace for the generated definitions."),
        "out": attr.string(doc = "Output file name if Aeneas' naming differs from CamelCase of the LLBC name."),
        "split_files": attr.bool(doc = "Pass `-split-files`: types and functions in separate files."),
        "types_external": attr.label(allow_single_file = [".lean"], doc = "Your `TypesExternal.lean` (Lean module system file)."),
        "funs_external": attr.label(allow_single_file = [".lean"], doc = "Your `FunsExternal.lean` (Lean module system file)."),
        "aeneas_args": attr.string_list(doc = "Extra Aeneas options."),
        "_wrapper": attr.label(default = "//aeneas/private:aeneas_wrapper", executable = True, cfg = "exec", allow_single_file = True),
    },
    toolchains = [_AENEAS_TOOLCHAIN],
)

def _diff_test_impl(ctx):
    generated = {f.basename: f for f in ctx.files.generated}
    pairs = []
    for c in ctx.files.committed:
        if c.basename not in generated:
            fail("{} has no generated counterpart; {} generates {}".format(
                c.short_path,
                ctx.attr.generated.label,
                sorted(generated.keys()),
            ))
        pairs.append((c, generated[c.basename]))

    script = ctx.actions.declare_file(ctx.label.name + ".sh")
    lines = ["#!/bin/sh", "status=0"]
    for c, g in pairs:
        lines.append("""if ! diff -u "{c}" "{g}"; then
  echo >&2 "{c} is out of date. Regenerate it with:"
  echo >&2 "  cp \\$(bazel cquery --output=files {label} | grep '/{base}$') {c}"
  status=1
fi""".format(c = c.short_path, g = g.short_path, label = ctx.attr.generated.label, base = c.basename))
    lines.append("exit $status")
    ctx.actions.write(script, "\n".join(lines) + "\n", is_executable = True)
    return [DefaultInfo(
        executable = script,
        runfiles = ctx.runfiles([f for pair in pairs for f in pair]),
    )]

generated_diff_test = rule(
    implementation = _diff_test_impl,
    doc = "Fails when committed copies of generated files differ from what the build generates. " +
          "Files are matched by base name.",
    attrs = {
        "generated": attr.label(mandatory = True, allow_files = True),
        "committed": attr.label_list(mandatory = True, allow_files = True),
    },
    test = True,
)
