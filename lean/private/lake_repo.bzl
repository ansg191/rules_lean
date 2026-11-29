"""`lake_packages_repo`: fetches a Lake project's dependencies with prebuilt oleans.

The repo copies a project's `lakefile`, `lake-manifest.json` and `lean-toolchain` into a
scratch workspace and runs the Bazel-downloaded `lake` there (never elan's):

1. `lake env true` clones every package at its manifest revision.
2. If Mathlib is a dependency, `lake exe cache get` downloads its prebuilt oleans
   (which also cover Batteries, Aesop, Qq, ProofWidgets, ...).
3. `lean.lake_prebuilt` archives are unpacked into their package's `.lake/build`.
4. Packages listed in `source_build` that still have no oleans are built with `lake build`.

Each package's `.lake/build/lib/lean` is then exposed file by file (never as a directory input,
so remote caching and execution see every file), wrapped in a `lean_prebuilt_library` named
after the package; `:all` groups them. The C code Lake
generated for the same modules (`.lake/build/ir`) becomes its `c_srcs`, and the packages it
requires (from its own `lake-manifest.json`) its `deps`, so a `lean_binary` can link it.

This rule needs the network plus `git` and `curl` on the host. Git revisions are pinned
by the manifest; the Mathlib cache is keyed by source hashes, not by a checksum Bazel checks.
"""

_BUILD_HEADER = """\
load("@rules_lean//lean:defs.bzl", "lean_prebuilt_library")

package(default_visibility = ["//visibility:public"])
"""

def _execute(rctx, env, args, what, timeout = 3600):
    cmd = ["/usr/bin/env", "-i"] + ["{}={}".format(k, v) for k, v in env.items()] + args
    rctx.report_progress(what)
    res = rctx.execute(cmd, working_directory = "ws", timeout = timeout, quiet = False)
    if res.return_code != 0:
        fail("{} failed (exit {}):\n{}\n{}".format(what, res.return_code, res.stdout, res.stderr))
    return res

def lean_toolchain_error(content, version):
    """Checks a `lean-toolchain` file against the Bazel Lean version.

    Args:
      content: The file's contents, e.g. `leanprover/lean4:v4.36.0`.
      version: The Bazel toolchain's Lean version, e.g. `4.36.0`.

    Returns:
      None if they match, else an error message.
    """
    pin = content.strip()
    if pin.endswith(":v" + version) or pin == "v" + version:
        return None
    return "pins `{}` but the Bazel Lean toolchain is {}. Change lean.toolchain(version = ...) to match.".format(pin, version)

def package_dirs(manifest):
    """Maps each package in a parsed `lake-manifest.json` to its directory in the workspace.

    Args:
      manifest: The decoded manifest.

    Returns:
      struct(dirs = {name: path relative to the workspace}, error = None or a message).
    """
    packages_dir = manifest.get("packagesDir") or ".lake/packages"
    dirs = {}
    for pkg in manifest.get("packages", []):
        if pkg.get("type", "git") != "git":
            return struct(dirs = {}, error = "package `{}` has type `{}`; only git packages are supported".format(
                pkg.get("name"),
                pkg.get("type"),
            ))
        sub = pkg.get("subDir") or ""
        dirs[pkg["name"]] = packages_dir + "/" + pkg["name"] + ("/" + sub if sub else "")
    return struct(dirs = dirs, error = None)

def package_requires(rctx, path, available):
    """The packages (among `available`) that the package at `path` depends on.

    Read from the package's own `lake-manifest.json`, which lists its transitive dependencies.
    """
    manifest = rctx.path(path + "/lake-manifest.json")
    if not manifest.exists:
        return []
    names = [p.get("name") for p in json.decode(rctx.read(manifest)).get("packages", [])]
    return sorted([n for n in names if n in available])

def _lake_packages_repo_impl(rctx):
    lean = rctx.path(rctx.attr.lean)
    lean_root = lean.dirname.dirname
    version = rctx.attr.lean_version

    if rctx.attr.lean_toolchain:
        err = lean_toolchain_error(rctx.read(rctx.attr.lean_toolchain), version)
        if err:
            fail("{} {}".format(rctx.attr.lean_toolchain, err))

    # Copies, not symlinks: Lake may rewrite the manifest and must not touch the source tree.
    lakefile = rctx.path(rctx.attr.lakefile)
    rctx.file("ws/" + lakefile.basename, rctx.read(lakefile))
    manifest_text = rctx.read(rctx.attr.manifest)
    rctx.file("ws/lake-manifest.json", manifest_text)
    rctx.file("ws/lean-toolchain", "leanprover/lean4:v{}\n".format(version))
    layout = package_dirs(json.decode(manifest_text))
    if layout.error:
        fail("{}: {}".format(rctx.attr.manifest, layout.error))
    packages = {name: "ws/" + path for name, path in layout.dirs.items()}

    host_env = rctx.os.environ
    env = {
        "PATH": "{}/bin:{}".format(lean_root, host_env.get("PATH", "/usr/bin:/bin")),
        "HOME": host_env.get("HOME", str(rctx.path("home"))),
        "LEAN_SYSROOT": str(lean_root),
        "LAKE_HOME": str(lean_root),
        "LEAN": str(lean),
        "LAKE": str(lean_root) + "/bin/lake",
    }
    for var in ("MATHLIB_CACHE_DIR", "XDG_CACHE_HOME", "SSL_CERT_FILE", "HTTPS_PROXY", "https_proxy"):
        if var in host_env:
            env[var] = host_env[var]
    lake = str(lean_root) + "/bin/lake"

    _execute(rctx, env, [lake, "env", "true"], "Cloning Lake packages")

    if "mathlib" in packages:
        _execute(
            rctx,
            env,
            [lake, "exe", "cache", "get"] + rctx.attr.cache_roots,
            "Downloading the Mathlib cache",
        )

    for archive, pkg in rctx.attr.prebuilt.items():
        if pkg not in packages:
            fail("lean.lake_prebuilt: package `{}` is not in {}".format(pkg, rctx.attr.manifest))
        rctx.report_progress("Unpacking prebuilt " + pkg)
        rctx.extract(archive, output = packages[pkg] + "/.lake/build")

    for name in rctx.attr.source_build:
        if name not in packages:
            fail("source_build: package `{}` is not in {}".format(name, rctx.attr.manifest))
        if not rctx.path(packages[name] + "/.lake/build/lib/lean").exists:
            _execute(rctx, env, [lake, "build", "@" + name], "Building Lake package " + name)

    # Packages that nothing prebuilt (e.g. `Cli`, which only Mathlib's executables use) are
    # left out. Importing one fails at compile time with an unknown-module error.
    oleans = []
    for name, path in packages.items():
        if not rctx.path(path + "/.lake/build/lib/lean").exists:
            print("rules_lean: Lake package `{}` has no oleans and is not exposed. ".format(name) +
                  "Use lean.lake_prebuilt() or source_build if your code imports it.")
            continue
        rctx.symlink(path + "/.lake/build/lib/lean", "oleans/" + name)
        if rctx.path(path + "/.lake/build/ir").exists:
            rctx.symlink(path + "/.lake/build/ir", "ir/" + name)
        oleans.append(name)

    if rctx.attr.check_imports:
        rctx.file("ws/BazelCheck.lean", "\n".join(["import " + m for m in rctx.attr.check_imports]) + "\n")
        lean_path = ":".join([str(rctx.path("oleans/" + n)) for n in oleans] + [str(lean_root) + "/lib/lean"])
        _execute(rctx, dict(env, LEAN_PATH = lean_path), [str(lean), "BazelCheck.lean"], "Checking imports")

    build = [_BUILD_HEADER]
    for name in sorted(oleans):
        build.append("""lean_prebuilt_library(
    name = "{name}",
    root = "oleans/{name}",
    srcs = glob(
        [
            "oleans/{name}/**/*.olean",
            "oleans/{name}/**/*.olean.server",
            "oleans/{name}/**/*.olean.private",
            "oleans/{name}/**/*.ir",
            "oleans/{name}/**/*.ir.sig",
        ],
        allow_empty = True,
    ),
    c_srcs = glob(["ir/{name}/**/*.c"], allow_empty = True),
    deps = {deps},
)
""".format(name = name, deps = repr([":" + d for d in package_requires(rctx, packages[name], oleans) if d != name])))
    build.append("""lean_prebuilt_library(
    name = "all",
    deps = {deps},
)
""".format(deps = repr([":" + n for n in sorted(oleans)])))
    rctx.file("BUILD.bazel", "\n".join(build))

lake_packages_repo = repository_rule(
    implementation = _lake_packages_repo_impl,
    attrs = {
        "lakefile": attr.label(mandatory = True),
        "manifest": attr.label(mandatory = True),
        "lean_toolchain": attr.label(),
        "cache_roots": attr.string_list(),
        "source_build": attr.string_list(),
        "check_imports": attr.string_list(),
        "prebuilt": attr.label_keyed_string_dict(),
        "lean": attr.label(mandatory = True),
        "lean_version": attr.string(mandatory = True),
    },
    environ = ["MATHLIB_CACHE_DIR", "XDG_CACHE_HOME"],
)
