"""Repository rules that download Lean and register toolchains for it."""

load(":versions.bzl", "PLATFORMS", "lean_strip_prefix", "lean_url")

_TOOLCHAIN_BUILD = """\
load("@rules_lean//lean:toolchain.bzl", "lean_toolchain")
load("@rules_lean//lean/private:runtime.bzl", "lean_runtime")

package(default_visibility = ["//visibility:public"])

exports_files(["bin/lean", "bin/lake", "bin/leanc"])

# What `lean` reads, file by file (no directory inputs, for remote caching and execution).
filegroup(
    name = "lib",
    srcs = glob(
        [
            "lib/lean/**/*.olean",
            "lib/lean/**/*.olean.server",
            "lib/lean/**/*.olean.private",
            "lib/lean/**/*.ir",
            "lib/lean/**/*.ir.sig",
            "lib/lean/*.so",
            "lib/lean/*.dylib",
        ],
        allow_empty = True,
    ),
)

lean_toolchain(
    name = "toolchain",
    lean = "bin/lean",
    lake = "bin/lake",
    leanc = "bin/leanc",
    lib = [":lib"],
    version = "{version}",
)

# The Lean runtime and standard library for programs that run on {platform}. These are
# target-platform files, so `@lean_toolchains//:runtime` selects one of these by target.
lean_runtime(
    name = "runtime",
    hdrs = glob(["include/lean/*.h"]),
    include_dir = "include",
    linkopts = {linkopts},
    static_libs = {libs},
)

# The libc++ Lean's C++ runtime was built against. Only the Linux archives ship it; it is
# linked when --@rules_lean//lean:bundled_libcxx is set.
lean_runtime(
    name = "libcxx",
    static_libs = {libcxx},
)
"""

# Static libraries in dependents-first order, so linkers that resolve archives in a single
# pass (GNU ld) find every symbol. Unreferenced archive members are not linked.
_RUNTIME_LIBS = [
    ("Lake", "lib/lean/libLake.a"),
    ("LeanExport", "lib/lean/libLeanExport.a"),
    ("Lean", "lib/lean/libLean.a"),
    ("Std", "lib/lean/libStd.a"),
    ("Init", "lib/lean/libInit.a"),
    ("leanrt", "lib/lean/libleanrt.a"),
    ("leancpp", "lib/lean/libleancpp.a"),
    ("cadical", "lib/lean/libcadical.a"),
    ("uv", "lib/libuv.a"),
    ("gmp", "lib/libgmp.a"),
    ("ssl", "lib/libssl.a"),
    ("crypto", "lib/libcrypto.a"),
]

_LIBCXX_LIBS = [
    ("cxx", "lib/libc++.a"),
    ("cxxabi", "lib/libc++abi.a"),
    ("unwind", "lib/libunwind.a"),
]

def _lean_toolchain_repo_impl(rctx):
    version = rctx.attr.version
    platform = rctx.attr.platform
    rctx.download_and_extract(
        url = lean_url(version, platform),
        sha256 = rctx.attr.sha256,
        strip_prefix = lean_strip_prefix(version, platform),
    )
    libcxx = [(n, p) for n, p in _LIBCXX_LIBS if rctx.path(p).exists]
    if platform.startswith("linux"):
        linkopts = ["-lm", "-ldl", "-lpthread"]
    else:
        linkopts = []
    rctx.file("BUILD.bazel", _TOOLCHAIN_BUILD.format(
        version = version,
        platform = platform,
        linkopts = repr(linkopts),
        libs = repr([p for _, p in _RUNTIME_LIBS]),
        libcxx = repr([p for _, p in libcxx]),
    ))

lean_toolchain_repo = repository_rule(
    implementation = _lean_toolchain_repo_impl,
    doc = "Downloads one Lean release archive for one platform.",
    attrs = {
        "version": attr.string(mandatory = True),
        "platform": attr.string(mandatory = True, values = PLATFORMS.keys()),
        "sha256": attr.string(mandatory = True),
    },
)

def _lean_toolchains_hub_impl(rctx):
    lines = [
        "load(\"@rules_lean//lean/private:runtime.bzl\", \"lean_runtime\")",
        "",
        "package(default_visibility = [\"//visibility:public\"])",
        "",
        "# For targets Lean ships no runtime for: proofs still build, lean_binary says why it can't.",
        "lean_runtime(name = \"unavailable\")",
        "",
    ]

    # Runtime libraries are chosen by *target* platform; the compiler by exec platform.
    for platform in rctx.attr.repos:
        lines.append("config_setting(name = \"target_{}\", constraint_values = {})".format(platform, repr(PLATFORMS[platform])))
    for target in ("runtime", "libcxx"):
        cases = {":target_" + p: "@{}//:{}".format(r, target) for p, r in rctx.attr.repos.items()}
        cases["//conditions:default"] = ":unavailable"
        lines.append("""
alias(
    name = "{name}",
    actual = select({cases}),
)
""".format(name = target, cases = repr(cases)))

    for platform, repo in rctx.attr.repos.items():
        lines.append("""toolchain(
    name = "{platform}",
    exec_compatible_with = {constraints},
    toolchain = "@{repo}//:toolchain",
    toolchain_type = "@rules_lean//lean:toolchain_type",
)
""".format(platform = platform, constraints = repr(PLATFORMS[platform]), repo = repo))
    rctx.file("BUILD.bazel", "\n".join(lines))

lean_toolchains_hub = repository_rule(
    implementation = _lean_toolchains_hub_impl,
    doc = "Declares one `toolchain()` per downloaded platform.",
    attrs = {
        "repos": attr.string_dict(doc = "Lean platform suffix -> apparent repo name."),
    },
)
