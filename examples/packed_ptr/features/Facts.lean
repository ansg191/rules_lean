import Features.Code.Funs

/-! Facts that only hold if Charon saw the crate's build-script outputs. -/

open Aeneas Aeneas.Std Result Features

-- OUT_DIR: SCALE is defined in a file the build script writes.
theorem scale_is_three : SCALE = 3#u32 := by unfold SCALE; rfl

-- cargo:rustc-env: OFFSET is env!("FEATURES_OFFSET").
theorem offset_is_seven : OFFSET = toStr "7" := by unfold OFFSET; rfl

-- cargo:rustc-cfg: fast_path only exists under `has_fast_path`.
example : Std.U32 → Result Std.U32 := fast_path

-- The opaque function and type come from FunsExternal.lean and TypesExternal.lean.
noncomputable example : Std.U32 → Result Std.U32 := scaled_checksum
example : Handle → Result Handle := same_handle
