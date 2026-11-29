import Lake
open Lake DSL

require Cli from git
  "https://github.com/leanprover/lean4-cli" @ "v4.36.0"

package «lake-test» {}

lean_lib «LakeTest»
