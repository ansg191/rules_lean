"""Providers for the aeneas module."""

AeneasToolchainInfo = provider(
    doc = "Aeneas and Charon binaries from one release.",
    fields = {
        "aeneas": "File: the `aeneas` executable.",
        "charon": "File: the `charon` executable.",
        "charon_driver": "File: `charon-driver`, next to `charon`.",
        "files": "depset[File]: every file the binaries need at run time (incl. bundled libs).",
        "rust_nightly": "string: the Rust nightly date `charon-driver` links against, e.g. `2026-11-25`.",
    },
)
