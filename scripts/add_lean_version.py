#!/usr/bin/env python3
"""Adds a Lean release's archive checksums to lean/private/versions.json.

Usage: scripts/add_lean_version.py 4.37.0     (or v4.37.0, or `latest`)

Reads the sha256 `digest` the GitHub release API reports for each lean-<v>-<platform>.tar.zst
asset. Needs the `gh` CLI (authenticated, to avoid rate limits).
"""

import json
import pathlib
import subprocess
import sys

PLATFORMS = ["darwin", "darwin_aarch64", "linux", "linux_aarch64"]
VERSIONS = pathlib.Path(__file__).resolve().parent.parent / "lean" / "private" / "versions.json"


def gh_api(path):
    return json.loads(subprocess.run(["gh", "api", path], check=True, capture_output=True, text=True).stdout)


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    arg = sys.argv[1]
    release = gh_api("repos/leanprover/lean4/releases/latest" if arg == "latest" else
                     "repos/leanprover/lean4/releases/tags/v" + arg.removeprefix("v"))
    version = release["tag_name"].removeprefix("v")

    assets = {a["name"]: a.get("digest") or "" for a in release["assets"]}
    shas = {}
    for platform in PLATFORMS:
        name = "lean-{}-{}.tar.zst".format(version, platform)
        digest = assets.get(name, "")
        if not digest.startswith("sha256:"):
            sys.exit("release v{} has no sha256 digest for {}".format(version, name))
        shas[platform] = digest.removeprefix("sha256:")

    versions = json.loads(VERSIONS.read_text())
    versions[version] = shas
    VERSIONS.write_text(json.dumps(dict(sorted(versions.items())), indent=2) + "\n")
    print("Added Lean {} to {}".format(version, VERSIONS))


if __name__ == "__main__":
    main()
