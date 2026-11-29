"""The `lean_toolchain` rule."""

load("//lean/private:providers.bzl", "LeanToolchainInfo")

def _lean_toolchain_impl(ctx):
    # The directory the files of `lib` sit in, as an exec-root relative path.
    root = "/".join([p for p in [ctx.label.workspace_root, ctx.label.package, ctx.attr.lib_dir] if p])
    info = LeanToolchainInfo(
        lean = ctx.executable.lean,
        lake = ctx.executable.lake,
        leanc = ctx.executable.leanc,
        files = depset([ctx.executable.lean] + ctx.files.lib + ctx.files.data),
        stdlib_path = root + "/lean",
        version = ctx.attr.version,
    )
    return [
        platform_common.ToolchainInfo(lean = info),
        info,
    ]

lean_toolchain = rule(
    implementation = _lean_toolchain_impl,
    doc = "Declares a Lean toolchain. Register it with `toolchain(toolchain_type = \"@rules_lean//lean:toolchain_type\")`.",
    attrs = {
        "lean": attr.label(mandatory = True, executable = True, cfg = "exec", allow_single_file = True),
        "lake": attr.label(mandatory = True, executable = True, cfg = "exec", allow_single_file = True),
        "leanc": attr.label(mandatory = True, executable = True, cfg = "exec", allow_single_file = True),
        "lib": attr.label_list(
            mandatory = True,
            allow_files = True,
            cfg = "exec",
            doc = "The files under `lib_dir` that `lean` reads: the Init/Std/Lean/Lake oleans and IR, " +
                  "and the shared libraries the `lean` binary links.",
        ),
        "lib_dir": attr.string(default = "lib", doc = "Directory of `lib`, relative to this package."),
        "data": attr.label_list(allow_files = True, cfg = "exec"),
        "version": attr.string(mandatory = True),
    },
)
