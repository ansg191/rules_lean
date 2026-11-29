-- Lean definitions for the crate's opaque types (`opaque` in BUILD.bazel), from the template
-- Aeneas prints when this file is missing.
module
public import Aeneas
@[expose] public section
open Aeneas Aeneas.Std Result ControlFlow Error

/-- [features::Handle] -/
def Handle : Type := Std.U32
