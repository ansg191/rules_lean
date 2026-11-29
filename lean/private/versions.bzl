"""Helpers for Lean releases.

Archive checksums for known versions live in `versions.json` next to this file; add a
version with `scripts/add_lean_version.py <version>`.
"""

VERSIONS_JSON = Label("//lean/private:versions.json")

# Lean platform suffix -> Bazel constraints.
PLATFORMS = {
    "darwin": ["@platforms//os:macos", "@platforms//cpu:x86_64"],
    "darwin_aarch64": ["@platforms//os:macos", "@platforms//cpu:aarch64"],
    "linux": ["@platforms//os:linux", "@platforms//cpu:x86_64"],
    "linux_aarch64": ["@platforms//os:linux", "@platforms//cpu:aarch64"],
}

def lean_url(version, platform):
    return "https://github.com/leanprover/lean4/releases/download/v{v}/lean-{v}-{p}.tar.zst".format(
        v = version,
        p = platform,
    )

def lean_strip_prefix(version, platform):
    return "lean-{v}-{p}".format(v = version, p = platform)
