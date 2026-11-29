"""Unit tests for the pure helpers of lean.lake_packages()."""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load("//lean/private:lake_repo.bzl", "lean_toolchain_error", "package_dirs")

def _lean_toolchain_test(ctx):
    env = unittest.begin(ctx)
    asserts.equals(env, None, lean_toolchain_error("leanprover/lean4:v4.36.0\n", "4.36.0"))
    asserts.equals(env, None, lean_toolchain_error("v4.36.0", "4.36.0"))
    asserts.true(env, lean_toolchain_error("leanprover/lean4:v4.35.0", "4.36.0") != None)
    asserts.true(env, lean_toolchain_error("leanprover/lean4:v4.36.0-rc1", "4.36.0") != None)
    asserts.true(env, lean_toolchain_error("leanprover/lean4:nightly", "4.36.0") != None)
    return unittest.end(env)

def _package_dirs_test(ctx):
    env = unittest.begin(ctx)

    # Shapes taken from the packed_ptr manifest: a subDir package and a plain one.
    layout = package_dirs({
        "packagesDir": ".lake/packages",
        "packages": [
            {"name": "aeneas", "type": "git", "subDir": "backends/lean"},
            {"name": "mathlib", "type": "git", "subDir": None},
        ],
    })
    asserts.equals(env, None, layout.error)
    asserts.equals(env, {
        "aeneas": ".lake/packages/aeneas/backends/lean",
        "mathlib": ".lake/packages/mathlib",
    }, layout.dirs)

    # packagesDir is optional and may be customised.
    asserts.equals(env, {"Cli": ".lake/packages/Cli"}, package_dirs({"packages": [{"name": "Cli", "type": "git"}]}).dirs)
    asserts.equals(env, {"Cli": "deps/Cli"}, package_dirs({"packagesDir": "deps", "packages": [{"name": "Cli", "type": "git"}]}).dirs)
    asserts.equals(env, {}, package_dirs({"packages": []}).dirs)
    return unittest.end(env)

def _path_packages_rejected_test(ctx):
    env = unittest.begin(ctx)
    layout = package_dirs({"packages": [{"name": "local", "type": "path", "dir": "../local"}]})
    asserts.true(env, layout.error != None and "only git packages" in layout.error, str(layout.error))
    return unittest.end(env)

lean_toolchain_test = unittest.make(_lean_toolchain_test)
package_dirs_test = unittest.make(_package_dirs_test)
path_packages_rejected_test = unittest.make(_path_packages_rejected_test)

def lake_repo_test_suite(name):
    unittest.suite(
        name,
        lean_toolchain_test,
        package_dirs_test,
        path_packages_rejected_test,
    )
