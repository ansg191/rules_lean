// Exercises the three build-script outputs Charon must see.
use std::{env, fs, path::Path};

fn main() {
    let out = env::var("OUT_DIR").unwrap();
    // OUT_DIR: generated code, `include!`d by lib.rs.
    fs::write(Path::new(&out).join("generated.rs"), "pub const SCALE: u32 = 3;\n").unwrap();
    // cargo:rustc-cfg: enables `fast_path` in lib.rs.
    println!("cargo:rustc-cfg=has_fast_path");
    // cargo:rustc-env: read with env!() in lib.rs.
    println!("cargo:rustc-env=FEATURES_OFFSET=7");
}
