/-- Implemented in C, in ffi.c. -/
@[extern "rules_lean_test_add"]
opaque cAdd : UInt32 → UInt32 → UInt32

def greeting (name : String) : String := s!"Hello, {name}!"
