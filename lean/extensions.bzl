"""The `lean` module extension.

Tags:
  lean.toolchain(version)              downloads Lean and registers toolchains (hub: @lean_toolchains)
  lean.imports(name, roots)            scans Lean headers into @<name>//:imports.bzl
  lean.lake_packages(name, ...)        fetches Lake packages (Mathlib etc.) with prebuilt oleans
  lean.lake_prebuilt(repo, package, archive)
                                       unpacks a prebuilt `.lake/build` archive into one of those packages

Lake packages live in the same extension as the toolchain so the Lake repo can run the
exact Lean that the build actions use.
"""

load("//lean/private:imports_repo.bzl", "lean_imports_repo")
load("//lean/private:lake_repo.bzl", "lake_packages_repo")
load("//lean/private:toolchain_repo.bzl", "lean_toolchain_repo", "lean_toolchains_hub")
load("//lean/private:versions.bzl", "PLATFORMS", "VERSIONS_JSON")

_toolchain_tag = tag_class(
    doc = "Selects the Lean version. The root module's choice wins; otherwise the first one seen.",
    attrs = {
        "version": attr.string(mandatory = True, doc = "Lean version without the leading `v`, e.g. `4.36.0`."),
        "sha256s": attr.string_dict(doc = "Lean platform suffix -> sha256, for versions not built in."),
    },
)

_imports_tag = tag_class(
    doc = "Scans the `.lean` files under `roots` and writes `@<name>//:imports.bzl`.",
    attrs = {
        "name": attr.string(mandatory = True),
        "roots": attr.label_list(
            mandatory = True,
            doc = "Files (usually a package's BUILD file) whose directories are scanned recursively.",
        ),
    },
)

_lake_packages_tag = tag_class(
    doc = "Fetches every package in a Lake manifest and exposes its oleans as `lean_prebuilt_library` targets.",
    attrs = {
        "name": attr.string(mandatory = True),
        "lakefile": attr.label(mandatory = True, doc = "The project's `lakefile.lean` or `lakefile.toml`."),
        "manifest": attr.label(mandatory = True, doc = "The project's `lake-manifest.json`."),
        "lean_toolchain": attr.label(doc = "The project's `lean-toolchain` file; checked against the Bazel toolchain."),
        "cache_roots": attr.string_list(
            doc = "Mathlib modules passed to `lake exe cache get` so only their import closure is downloaded. " +
                  "Empty downloads the whole Mathlib cache.",
        ),
        "source_build": attr.string_list(doc = "Packages without prebuilt oleans that may be built with `lake build`."),
        "check_imports": attr.string_list(
            doc = "Modules (e.g. `Aeneas`) compiled once at fetch time to check the oleans load together.",
        ),
    },
)

_lake_prebuilt_tag = tag_class(
    doc = "Unpacks a prebuilt Lake build archive (the contents of `.lake/build`) into one package.",
    attrs = {
        "repo": attr.string(mandatory = True, doc = "The `name` of a `lean.lake_packages` tag."),
        "package": attr.string(mandatory = True, doc = "The package name in the Lake manifest."),
        "archive": attr.label(mandatory = True),
    },
)

def _host_platform(mctx):
    os = "darwin" if mctx.os.name.startswith("mac") else "linux"
    return os + ("_aarch64" if mctx.os.arch in ("aarch64", "arm64") else "")

def _lean_impl(mctx):
    # mctx.modules is in BFS order from the root, so the first tag seen is the root's if it has one.
    chosen = None
    for mod in mctx.modules:
        for tag in mod.tags.toolchain:
            if chosen == None:
                chosen = tag
    if chosen == None:
        fail("lean.toolchain() was not called by any module")

    known = json.decode(mctx.read(VERSIONS_JSON)).get(chosen.version, {})
    repos = {}
    for platform in PLATFORMS.keys():
        sha256 = chosen.sha256s.get(platform) or known.get(platform)
        if not sha256:
            fail(("No checksum for Lean {} on {}. Add the version with scripts/add_lean_version.py, " +
                  "or pass lean.toolchain(sha256s = ...).").format(chosen.version, platform))
        name = "lean_{}_{}".format(chosen.version.replace(".", "_"), platform)
        lean_toolchain_repo(
            name = name,
            version = chosen.version,
            platform = platform,
            sha256 = sha256,
        )
        repos[platform] = name
    lean_toolchains_hub(name = "lean_toolchains", repos = repos)

    for mod in mctx.modules:
        for tag in mod.tags.imports:
            lean_imports_repo(name = tag.name, roots = tag.roots)

    prebuilt = {}
    for mod in mctx.modules:
        for tag in mod.tags.lake_prebuilt:
            prebuilt.setdefault(tag.repo, {})[tag.archive] = tag.package

    host_repo = repos[_host_platform(mctx)]
    for mod in mctx.modules:
        for tag in mod.tags.lake_packages:
            lake_packages_repo(
                name = tag.name,
                lakefile = tag.lakefile,
                manifest = tag.manifest,
                lean_toolchain = tag.lean_toolchain,
                cache_roots = tag.cache_roots,
                source_build = tag.source_build,
                check_imports = tag.check_imports,
                prebuilt = prebuilt.get(tag.name, {}),
                lean = "@{}//:bin/lean".format(host_repo),
                lean_version = chosen.version,
            )

    return mctx.extension_metadata(reproducible = False)

lean = module_extension(
    implementation = _lean_impl,
    # The Lake repo runs the host's Lean, chosen from mctx.os; without these the lockfile
    # would replay one host's choice on another.
    os_dependent = True,
    arch_dependent = True,
    tag_classes = {
        "toolchain": _toolchain_tag,
        "imports": _imports_tag,
        "lake_packages": _lake_packages_tag,
        "lake_prebuilt": _lake_prebuilt_tag,
    },
)
