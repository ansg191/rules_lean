-- Lean definitions for the crate's opaque functions (`opaque` in BUILD.bazel), from the
-- template Aeneas prints when this file is missing.
module
public import Aeneas
public import Features.Code.Types
@[expose] public section
open Aeneas Aeneas.Std Result ControlFlow Error
open Features

/-- [features::checksum]: kept abstract, as in the template. -/
axiom checksum : Std.U32 → Result Std.U32
