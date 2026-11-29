"""Public API of rules_lean."""

load(
    "//lean/private:library.bzl",
    _lean_binary = "lean_binary",
    _lean_library = "lean_library",
    _lean_prebuilt_library = "lean_prebuilt_library",
    _lean_test = "lean_test",
)
load("//lean/private:providers.bzl", _LeanInfo = "LeanInfo", _LeanToolchainInfo = "LeanToolchainInfo")
load("//lean/private:test.bzl", _lean_build_test = "lean_build_test")

LeanInfo = _LeanInfo
LeanToolchainInfo = _LeanToolchainInfo
lean_binary = _lean_binary
lean_library = _lean_library
lean_prebuilt_library = _lean_prebuilt_library
lean_build_test = _lean_build_test
lean_test = _lean_test
