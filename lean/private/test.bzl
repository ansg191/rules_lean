"""`lean_build_test`: a test that passes when Lean targets build."""

load(":providers.bzl", "LeanInfo")

def _lean_build_test_impl(ctx):
    script = ctx.actions.declare_file(ctx.label.name + ".sh")
    ctx.actions.write(script, "#!/bin/sh\nexit 0\n", is_executable = True)
    files = depset(transitive = [t[LeanInfo].files for t in ctx.attr.targets])
    return [DefaultInfo(executable = script, runfiles = ctx.runfiles(transitive_files = files))]

lean_build_test = rule(
    implementation = _lean_build_test_impl,
    doc = "Passes when every target in `targets` builds. Pair with `warnings_as_errors = True` " +
          "on the libraries to also reject warnings, which include `sorry`.",
    attrs = {"targets": attr.label_list(mandatory = True, providers = [LeanInfo])},
    test = True,
)
