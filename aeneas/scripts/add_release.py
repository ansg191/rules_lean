#!/usr/bin/env python3
"""Adds an Aeneas nightly release to aeneas/aeneas/private/releases.json.

Usage: aeneas/scripts/add_release.py <tag|latest> [--default]

  tag        e.g. nightly-2026.11.27-0c19cd5, or `latest` for the newest release
  --default  also make it the default release, and point the Rust nightly toolchain in
             aeneas/MODULE.bazel at the nightly that release's Charon needs

Everything comes from the GitHub API, so no tarball is downloaded:
  - checksums from each release asset's sha256 `digest`,
  - the full Aeneas commit the tag points at,
  - the Rust nightly from Charon's `rust-toolchain` at the commit in Aeneas' `charon-pin`.
Needs the `gh` CLI (authenticated, to avoid rate limits).
"""

import base64
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
RELEASES = ROOT / "aeneas" / "private" / "releases.json"
MODULE = ROOT / "MODULE.bazel"

# Release asset suffix -> our platform name.
BINARY_PLATFORMS = ["linux-aarch64", "linux-x86_64", "macos-aarch64"]
LEAN_BUILD_TRIPLES = {
    "aarch64-unknown-linux-gnu": "linux-aarch64",
    "x86_64-unknown-linux-gnu": "linux-x86_64",
    "arm64-apple-darwin": "macos-aarch64",  # followed by an OS version, e.g. darwin24.6.0
}


def gh_api(path):
    return json.loads(subprocess.run(["gh", "api", path], check=True, capture_output=True, text=True).stdout)


def gh_file(repo, path, ref):
    data = gh_api("repos/{}/contents/{}?ref={}".format(repo, path, ref))
    return base64.b64decode(data["content"]).decode()


def sha256(asset):
    digest = asset.get("digest") or ""
    if not digest.startswith("sha256:"):
        sys.exit("asset {} has no sha256 digest".format(asset["name"]))
    return digest.removeprefix("sha256:")


def main():
    args = [a for a in sys.argv[1:] if a != "--default"]
    make_default = "--default" in sys.argv[1:]
    if len(args) != 1:
        sys.exit(__doc__)

    if args[0] == "latest":
        # Aeneas only publishes pre-releases, so /releases/latest doesn't work.
        tag = gh_api("repos/AeneasVerif/aeneas/releases?per_page=1")[0]["tag_name"]
    else:
        tag = args[0]
    release = gh_api("repos/AeneasVerif/aeneas/releases/tags/" + tag)

    binaries, lean_build = {}, {}
    for asset in release["assets"]:
        name = asset["name"]
        for platform in BINARY_PLATFORMS:
            if name == "aeneas-{}.tar.gz".format(platform):
                binaries[platform] = {"asset": name, "sha256": sha256(asset)}
        for triple, platform in LEAN_BUILD_TRIPLES.items():
            if name.startswith("lean-build-aeneas-" + triple) and name.endswith(".tar.gz"):
                lean_build[platform] = {"asset": name, "sha256": sha256(asset)}
    if not binaries:
        sys.exit("release {} has no aeneas-<platform>.tar.gz assets".format(tag))

    commit = gh_api("repos/AeneasVerif/aeneas/commits/" + tag)["sha"]
    charon_pin = re.findall(r"\b[0-9a-f]{40}\b", gh_file("AeneasVerif/aeneas", "charon-pin", commit))
    if not charon_pin:
        sys.exit("no commit found in charon-pin at {}".format(commit))
    toolchain = gh_file("AeneasVerif/charon", "charon/rust-toolchain", charon_pin[-1])
    m = re.search(r'channel\s*=\s*"nightly-(\d{4}-\d{2}-\d{2})"', toolchain)
    if not m:
        sys.exit("no nightly channel in Charon's rust-toolchain:\n" + toolchain)
    rust_nightly = m.group(1)

    table = json.loads(RELEASES.read_text())
    table["releases"][tag] = {
        "commit": commit,
        "rust_nightly": rust_nightly,
        "binaries": dict(sorted(binaries.items())),
        "lean_build": dict(sorted(lean_build.items())),
    }
    table["releases"] = dict(sorted(table["releases"].items()))
    if make_default:
        table["default"] = tag
    RELEASES.write_text(json.dumps(table, indent=2) + "\n")
    print("Added {} (commit {}, Rust nightly-{}) to {}".format(tag, commit, rust_nightly, RELEASES))

    if make_default:
        text = MODULE.read_text()
        new, n = re.subn(r'version = "nightly/\d{4}-\d{2}-\d{2}"', 'version = "nightly/{}"'.format(rust_nightly), text)
        if n != 1:
            sys.exit("expected exactly one nightly toolchain version in {}, found {}".format(MODULE, n))
        MODULE.write_text(new)
        print("Set the default release and the Rust nightly in {}".format(MODULE))
        print("Re-pin your lakefile's aeneas dependency to {} and run `lake update`.".format(commit))


if __name__ == "__main__":
    main()
