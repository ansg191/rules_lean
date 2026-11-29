import Aesop
import Batteries.Data.Array.Basic

/-! A native program linked against Mathlib-cache packages (Aesop, and Batteries via Aesop),
compiled from the C files the cache ships. -/

-- Aesop at compile time.
theorem append_nil' (xs : List Nat) : xs ++ [] = xs := by aesop

def main : IO UInt32 := do
  -- Batteries at run time.
  let found := #[1, 3, 5, 7].binSearch 5 (· < ·)
  IO.println s!"binSearch 5 = {found}"
  return if found == some 5 then 0 else 1
