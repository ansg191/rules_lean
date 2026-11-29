"""Helpers for Aeneas nightly releases.

The release table itself is `releases.json` next to this file; update it with
`aeneas/scripts/add_release.py`. Each release tarball holds `aeneas`, `charon`,
`charon-driver` and a `rust-toolchain` file naming the Rust nightly that `charon-driver`
links against. `lean_build` is the matching prebuilt Lake build of the Aeneas Lean library.
"""

RELEASES_JSON = Label("//aeneas/private:releases.json")

# Aeneas platform suffix -> Bazel constraints.
PLATFORMS = {
    "linux-aarch64": ["@platforms//os:linux", "@platforms//cpu:aarch64"],
    "linux-x86_64": ["@platforms//os:linux", "@platforms//cpu:x86_64"],
    "macos-aarch64": ["@platforms//os:macos", "@platforms//cpu:aarch64"],
}

def release_url(tag, asset):
    return "https://github.com/AeneasVerif/aeneas/releases/download/{}/{}".format(tag, asset)
