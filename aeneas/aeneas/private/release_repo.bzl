"""Repository rules that download prebuilt Aeneas releases."""

load(":releases.bzl", "PLATFORMS", "release_url")

_BUILD = """\
load("@aeneas//aeneas:toolchain.bzl", "aeneas_toolchain")

package(default_visibility = ["//visibility:public"])

exports_files(["aeneas", "charon", "charon-driver", "rust-toolchain"])

aeneas_toolchain(
    name = "toolchain",
    aeneas = "aeneas",
    charon = "charon",
    charon_driver = "charon-driver",
    data = {data},
    rust_nightly = "{rust_nightly}",
)
"""

def _aeneas_release_repo_impl(rctx):
    rctx.download_and_extract(
        url = release_url(rctx.attr.tag, rctx.attr.asset),
        sha256 = rctx.attr.sha256,
    )

    # The tarball's rust-toolchain is the source of truth; refuse a table that disagrees.
    want = "nightly-" + rctx.attr.rust_nightly
    if want not in rctx.read("rust-toolchain"):
        fail("{} pins a different Rust nightly than {} in releases.json:\n{}".format(
            rctx.attr.asset,
            want,
            rctx.read("rust-toolchain"),
        ))

    data = []
    if rctx.path("libs").exists:
        rctx.file("libs/BUILD.bazel", "filegroup(name = \"libs\", srcs = glob([\"*\"]), visibility = [\"//visibility:public\"])\n")
        data.append("//libs")

    # Don't expose the bundled Lean/Coq/F*/HOL4 backends as Bazel packages.
    rctx.delete("backends")
    rctx.file("BUILD.bazel", _BUILD.format(data = repr(data), rust_nightly = rctx.attr.rust_nightly))

aeneas_release_repo = repository_rule(
    implementation = _aeneas_release_repo_impl,
    attrs = {
        "tag": attr.string(mandatory = True),
        "asset": attr.string(mandatory = True),
        "sha256": attr.string(mandatory = True),
        "rust_nightly": attr.string(mandatory = True),
    },
)

def _aeneas_lean_build_repo_impl(rctx):
    os = "macos" if rctx.os.name.startswith("mac") else "linux"
    arch = "aarch64" if rctx.os.arch in ("aarch64", "arm64") else "x86_64"
    platform = "{}-{}".format(os, arch)
    lean_build = json.decode(rctx.attr.lean_build)
    if platform not in lean_build:
        fail("No prebuilt Aeneas Lean library for host {} in release {}".format(platform, rctx.attr.tag))
    entry = lean_build[platform]
    rctx.download(url = release_url(rctx.attr.tag, entry["asset"]), output = "lean-build.tar.gz", sha256 = entry["sha256"])
    rctx.file("BUILD.bazel", "exports_files([\"lean-build.tar.gz\"], visibility = [\"//visibility:public\"])\n")

aeneas_lean_build_repo = repository_rule(
    implementation = _aeneas_lean_build_repo_impl,
    doc = "The release's prebuilt Lake build (`.lake/build`) of the Aeneas Lean library, for the host.",
    attrs = {
        "tag": attr.string(mandatory = True),
        "lean_build": attr.string(mandatory = True, doc = "JSON: platform -> {asset, sha256}."),
    },
)

def _aeneas_toolchains_hub_impl(rctx):
    lines = ["package(default_visibility = [\"//visibility:public\"])", ""]
    for platform, repo in rctx.attr.repos.items():
        lines.append("""toolchain(
    name = "{platform}",
    exec_compatible_with = {constraints},
    toolchain = "@{repo}//:toolchain",
    toolchain_type = "@aeneas//aeneas:toolchain_type",
)
""".format(platform = platform, constraints = repr(PLATFORMS[platform]), repo = repo))
    rctx.file("BUILD.bazel", "\n".join(lines))

aeneas_toolchains_hub = repository_rule(
    implementation = _aeneas_toolchains_hub_impl,
    attrs = {"repos": attr.string_dict()},
)
