//! A small crate for the aeneas rules' tests: build-script outputs and opaque definitions.

include!(concat!(env!("OUT_DIR"), "/generated.rs"));

/// Only exists if the build script's `cargo:rustc-cfg` reached the compiler.
#[cfg(has_fast_path)]
pub fn fast_path(x: u32) -> u32 {
    x / 2
}

/// Comes from the build script's `cargo:rustc-env`.
pub const OFFSET: &str = env!("FEATURES_OFFSET");

pub fn scale(x: u32) -> u32 {
    x * SCALE
}

/// Translated as opaque (`charon --opaque`), so Aeneas asks for it in FunsExternal.lean.
pub fn checksum(x: u32) -> u32 {
    x ^ 0x5555
}

/// Opaque too: its definition goes in TypesExternal.lean.
pub struct Handle {
    _raw: u32,
}

pub fn scaled_checksum(x: u32) -> u32 {
    checksum(scale(x))
}

/// Uses the opaque type without looking inside it.
pub fn same_handle(h: &Handle) -> &Handle {
    h
}
