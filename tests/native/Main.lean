import Greet

def main (args : List String) : IO Unit := do
  let name := args.headD "Bazel"
  IO.println (greeting name)
  IO.println s!"40 + 2 = {cAdd 40 2} (computed in C)"
