import Std.Data.HashMap

/-! Lean functions exported to C under fixed symbol names, called from `reverse_ffi_test.c`. -/

@[export rules_lean_test_fib]
def fib (n : UInt32) : UInt32 := Id.run do
  let mut (a, b) := ((0 : UInt32), (1 : UInt32))
  for _ in [0:n.toNat] do
    (a, b) := (b, a + b)
  return a

@[export rules_lean_test_greet]
def greet (name : String) : String := s!"Hello, {name}, from Lean!"

/-- Uses Std, so the C side also exercises initializing imported modules. -/
@[export rules_lean_test_count_words]
def countWords (text : String) : UInt32 :=
  let words := text.splitOn " " |>.filter (· ≠ "")
  let m : Std.HashMap String Nat := words.foldl (fun m w => m.insert w (m.getD w 0 + 1)) {}
  m.size.toUInt32

/-- Set by the module initializer, so reading it checks that C ran the initializer. -/
initialize magic : UInt32 ← pure 42

@[export rules_lean_test_magic]
def getMagic (_ : Unit) : UInt32 := magic
