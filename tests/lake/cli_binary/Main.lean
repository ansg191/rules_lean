import Cli

/-! A native program that uses the prebuilt `Cli` Lake package (linked from Lake's C). -/

open Cli

def run (p : Parsed) : IO UInt32 := do
  let name := p.positionalArg! "name" |>.as! String
  let times := p.flag? "times" |>.map (·.as! Nat) |>.getD 1
  for _ in [0:times] do
    IO.println s!"Hello, {name}!"
  -- `lean_test` passes args "--times" "2" "Lake"; check Cli parsed them.
  return if name == "Lake" && times == 2 then 0 else 1

def cmd : Cmd := `[Cli|
  greet VIA run; ["0.1.0"]
  "Greets someone."

  FLAGS:
    t, times : Nat; "How many times."

  ARGS:
    name : String; "Who to greet."
]

def main (args : List String) : IO UInt32 :=
  cmd.validate args
