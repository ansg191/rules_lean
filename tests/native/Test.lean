import Greet
import Std.Data.HashMap

/-- Exits non-zero unless Std, the runtime, FFI and argument passing all work. -/
def main (args : List String) : IO UInt32 := do
  let m : Std.HashMap String Nat := ({} : Std.HashMap String Nat).insert "answer" 42
  let checks := [
    ("greeting", greeting "Bazel" == "Hello, Bazel!"),
    ("Std.HashMap", m.get? "answer" == some 42),
    ("FFI", cAdd 40 2 == 42),
    ("args", args == ["x", "y"]),
  ]
  let mut ok := true
  for (name, passed) in checks do
    IO.println s!"{if passed then "PASS" else "FAIL"} {name}"
    ok := ok && passed
  return if ok then 0 else 1
