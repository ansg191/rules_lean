"""Unit tests for the Lean header parser behind lean.imports()."""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load("//lean/private:imports_repo.bzl", "parse_header")

def _check(env, text, imports, is_module = False):
    h = parse_header(text)
    asserts.equals(env, imports, h.imports, "imports of:\n" + text)
    asserts.equals(env, is_module, h.is_module, "is_module of:\n" + text)

def _plain_imports_test(ctx):
    env = unittest.begin(ctx)
    _check(env, "import A\nimport B.C\n\ndef x := 1\n", ["A", "B.C"])
    _check(env, "def x := 1\n", [])
    _check(env, "", [])
    _check(env, "prelude\nimport Init.Core\n", ["Init.Core"])
    return unittest.end(env)

def _module_system_test(ctx):
    env = unittest.begin(ctx)

    # The header of a file Aeneas generates, and of Aeneas.lean itself.
    _check(
        env,
        "module\npublic import Aeneas\n@[expose] public section\nopen Aeneas\n",
        ["Aeneas"],
        is_module = True,
    )
    _check(
        env,
        "module\n\npublic import Aeneas.Std\npublic meta import Aeneas.Std\nimport all Foo\npublic section\n",
        ["Aeneas.Std", "Aeneas.Std", "Foo"],
        is_module = True,
    )
    return unittest.end(env)

def _comments_test(ctx):
    env = unittest.begin(ctx)
    _check(env, "-- import Fake\nimport Real -- import Fake2\n", ["Real"])
    _check(env, "/- import Fake\n   import Fake2 -/\nimport Real /- inline -/ import Real2\n", ["Real", "Real2"])
    _check(env, "/-! Module doc /- nested -/ import Fake -/\nimport A\n", ["A"])
    _check(env, "/-- doc -/\ndef x := 1\nimport NotAHeaderImport\n", [])
    return unittest.end(env)

def _stops_at_first_declaration_test(ctx):
    env = unittest.begin(ctx)
    _check(env, "import A\nopen A\nimport B\n", ["A"])
    _check(env, "import A\nset_option maxHeartbeats 0\n", ["A"])
    return unittest.end(env)

def _guillemets_test(ctx):
    env = unittest.begin(ctx)
    _check(env, "import «Foo».Bar\n", ["Foo.Bar"])
    return unittest.end(env)

plain_imports_test = unittest.make(_plain_imports_test)
module_system_test = unittest.make(_module_system_test)
comments_test = unittest.make(_comments_test)
stops_at_first_declaration_test = unittest.make(_stops_at_first_declaration_test)
guillemets_test = unittest.make(_guillemets_test)

def imports_test_suite(name):
    unittest.suite(
        name,
        plain_imports_test,
        module_system_test,
        comments_test,
        stops_at_first_declaration_test,
        guillemets_test,
    )
