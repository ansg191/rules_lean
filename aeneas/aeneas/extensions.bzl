"""The `aeneas` module extension.

    aeneas.release(tag = ..., lake_manifest = "//proofs:lake-manifest.json")

creates `@aeneas_toolchains` (registered by this module) and
`@aeneas_lean_build//:lean-build.tar.gz` (pass to `lean.lake_prebuilt`).

Known releases are listed in `//aeneas/private:releases.json`; add one with
`aeneas/scripts/add_release.py <tag>`.

When `lake_manifest` is given, the extension fails unless the manifest's `aeneas` package is
pinned to the commit the release was built from: the binaries and the Lean support library
must come from the same Aeneas commit.
"""

load("//aeneas/private:release_repo.bzl", "aeneas_lean_build_repo", "aeneas_release_repo", "aeneas_toolchains_hub")
load("//aeneas/private:releases.bzl", "PLATFORMS", "RELEASES_JSON")

_release_tag = tag_class(
    attrs = {
        "tag": attr.string(doc = "An Aeneas nightly release tag listed in releases.json. Defaults to its `default`."),
        "lake_manifest": attr.label(doc = "A `lake-manifest.json` whose `aeneas` package must match the release."),
    },
)

def _check_manifest(mctx, tag, commit, manifest):
    data = json.decode(mctx.read(manifest))
    for pkg in data.get("packages", []):
        if pkg.get("name") == "aeneas":
            if pkg.get("rev") != commit:
                fail(("{} pins aeneas at {}, but Aeneas release {} was built from {}. " +
                      "Use the release built from that commit, or re-pin the lakefile.").format(
                    manifest,
                    pkg.get("rev"),
                    tag,
                    commit,
                ))
            return
    fail("{} has no `aeneas` package".format(manifest))

def _aeneas_impl(mctx):
    table = json.decode(mctx.read(RELEASES_JSON))
    releases = table["releases"]

    # BFS order: the root module's tag, if any, wins.
    tag = None
    for mod in mctx.modules:
        for t in mod.tags.release:
            if tag == None and t.tag:
                tag = t.tag
    tag = tag or table["default"]
    if tag not in releases:
        fail("Unknown Aeneas release {}. Known: {}. Add it with aeneas/scripts/add_release.py.".format(
            tag,
            sorted(releases.keys()),
        ))
    release = releases[tag]

    for mod in mctx.modules:
        for t in mod.tags.release:
            if t.lake_manifest:
                _check_manifest(mctx, tag, release["commit"], t.lake_manifest)

    repos = {}
    for platform, binary in release["binaries"].items():
        if platform not in PLATFORMS:
            continue
        name = "aeneas_" + platform.replace("-", "_")
        aeneas_release_repo(
            name = name,
            tag = tag,
            asset = binary["asset"],
            sha256 = binary["sha256"],
            rust_nightly = release["rust_nightly"],
        )
        repos[platform] = name
    aeneas_toolchains_hub(name = "aeneas_toolchains", repos = repos)
    aeneas_lean_build_repo(
        name = "aeneas_lean_build",
        tag = tag,
        lean_build = json.encode(release["lean_build"]),
    )
    return mctx.extension_metadata(reproducible = True)

aeneas = module_extension(
    implementation = _aeneas_impl,
    tag_classes = {"release": _release_tag},
)
