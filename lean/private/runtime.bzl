"""`lean_runtime`: the Lean runtime and standard library as a C/C++ dependency.

Unlike a `cc_library`, this needs no C/C++ toolchain to be analyzed: without one it provides
only the headers. Every `lean_library` depends on the runtime, so proof-only builds must
work on platforms with no C/C++ toolchain registered.
"""

load("@rules_cc//cc:find_cc_toolchain.bzl", "find_cc_toolchain", "use_cc_toolchain")
load("@rules_cc//cc/common:cc_common.bzl", "cc_common")
load("@rules_cc//cc/common:cc_info.bzl", "CcInfo")

LeanRuntimeInfo = provider(
    doc = "Whether a Lean runtime exists for the target platform.",
    fields = {"available": "bool: True when static libraries for the target are known."},
)

def _lean_runtime_impl(ctx):
    deps = [d[CcInfo] for d in ctx.attr.deps]
    available = bool(ctx.files.static_libs) or any([d[LeanRuntimeInfo].available for d in ctx.attr.deps])

    includes = []
    if ctx.attr.include_dir:
        includes.append("/".join([p for p in [ctx.label.workspace_root, ctx.label.package, ctx.attr.include_dir] if p]))
    compilation_context = cc_common.create_compilation_context(
        headers = depset(ctx.files.hdrs),
        includes = depset(includes),
    )

    linking_context = None
    cc_toolchain = find_cc_toolchain(ctx, mandatory = False)
    if cc_toolchain and (ctx.files.static_libs or ctx.attr.linkopts):
        features = cc_common.configure_features(
            ctx = ctx,
            cc_toolchain = cc_toolchain,
            requested_features = ctx.features,
            unsupported_features = ctx.disabled_features,
        )

        # One linker input keeps the archives in the order given (dependents first).
        libraries = [
            cc_common.create_library_to_link(
                actions = ctx.actions,
                feature_configuration = features,
                cc_toolchain = cc_toolchain,
                static_library = lib,
            )
            for lib in ctx.files.static_libs
        ]
        linking_context = cc_common.create_linking_context(
            linker_inputs = depset([cc_common.create_linker_input(
                owner = ctx.label,
                libraries = depset(libraries),
                user_link_flags = ctx.attr.linkopts,
            )]),
        )

    own = CcInfo(compilation_context = compilation_context, linking_context = linking_context)
    return [
        cc_common.merge_cc_infos(direct_cc_infos = [own], cc_infos = deps),
        LeanRuntimeInfo(available = available),
    ]

lean_runtime = rule(
    implementation = _lean_runtime_impl,
    attrs = {
        "hdrs": attr.label_list(allow_files = [".h"]),
        "include_dir": attr.string(doc = "Directory, relative to this package, to add to the include path."),
        "static_libs": attr.label_list(allow_files = [".a"], doc = "Archives, dependents first."),
        "linkopts": attr.string_list(),
        "deps": attr.label_list(providers = [CcInfo, LeanRuntimeInfo]),
    },
    toolchains = use_cc_toolchain(mandatory = False),
    fragments = ["cpp"],
)
