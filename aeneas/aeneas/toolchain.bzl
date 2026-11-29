"""The `aeneas_toolchain` rule.

Prebuilt release binaries fill it today; a from-source build can register another
`toolchain()` of `@aeneas//aeneas:toolchain_type` with the same provider later.
"""

load("//aeneas/private:providers.bzl", "AeneasToolchainInfo")

def _aeneas_toolchain_impl(ctx):
    info = AeneasToolchainInfo(
        aeneas = ctx.executable.aeneas,
        charon = ctx.executable.charon,
        charon_driver = ctx.executable.charon_driver,
        files = depset(
            [ctx.executable.aeneas, ctx.executable.charon, ctx.executable.charon_driver] + ctx.files.data,
        ),
        rust_nightly = ctx.attr.rust_nightly,
    )
    return [platform_common.ToolchainInfo(aeneas = info), info]

aeneas_toolchain = rule(
    implementation = _aeneas_toolchain_impl,
    attrs = {
        "aeneas": attr.label(mandatory = True, executable = True, cfg = "exec", allow_single_file = True),
        "charon": attr.label(mandatory = True, executable = True, cfg = "exec", allow_single_file = True),
        "charon_driver": attr.label(mandatory = True, executable = True, cfg = "exec", allow_single_file = True),
        "data": attr.label_list(allow_files = True, cfg = "exec", doc = "Run-time files, e.g. bundled shared libraries."),
        "rust_nightly": attr.string(mandatory = True, doc = "Rust nightly date, e.g. `2026-11-25`."),
    },
)
