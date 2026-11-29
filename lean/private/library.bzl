"""`lean_library`, `lean_binary`, `lean_test` and `lean_prebuilt_library`."""

load("@rules_cc//cc:find_cc_toolchain.bzl", "find_cc_toolchain", "use_cc_toolchain")
load("@rules_cc//cc/common:cc_common.bzl", "cc_common")
load("@rules_cc//cc/common:cc_info.bzl", "CcInfo")
load(":providers.bzl", "LeanInfo")
load(":runtime.bzl", "LeanRuntimeInfo")

_TOOLCHAIN = "//lean:toolchain_type"

# What `leanc` passes when compiling Lean's C. `-ffp-contract=off` keeps Float semantics
# (no fused multiply-add); `-w` because generated code trips many warnings.
_LEAN_COPTS = ["-ffp-contract=off", "-w"]

def module_name(file, package, strip_prefix):
    """Derives a Lean module name from a source or generated file.

    The name is the path relative to the Bazel package (and `strip_prefix`), with `/` -> `.`.
    """
    rel = file.short_path
    if rel.startswith("../"):
        # External repository: ../<repo>/<path>
        rel = rel.split("/", 2)[2]
    if package:
        if not rel.startswith(package + "/"):
            fail("{} is not under package {}".format(file.short_path, package))
        rel = rel[len(package) + 1:]
    if strip_prefix:
        prefix = strip_prefix.strip("/") + "/"
        if not rel.startswith(prefix):
            fail("{} is not under strip_prefix {}".format(rel, strip_prefix))
        rel = rel[len(prefix):]
    if not rel.endswith(".lean"):
        fail("Lean sources must end in .lean: " + file.short_path)
    return rel[:-len(".lean")].replace("/", ".")

def _closure(roots, edges):
    """Transitive closure of `roots` over `edges` (dict name -> list of names). No recursion in Starlark."""
    seen = {}
    stack = list(roots)
    for _ in range(1 << 20):
        if not stack:
            break
        cur = stack.pop()
        if cur in seen:
            continue
        seen[cur] = True
        stack.extend(edges.get(cur, []))
    return seen.keys()

def _setup_entry(m):
    first = [m.olean.path]
    if m.server:
        first += [m.server.path, m.private.path]
    second = [m.ir_sig.path, m.ir.path] if m.ir_sig else []
    return struct(name = m.name, arts = [first, second] if second else [first])

def _compile_lean(ctx):
    """Declares one `lean` action per module in `srcs`; returns struct(lean_info, c_files, files)."""
    tc = ctx.toolchains[_TOOLCHAIN].lean
    lean_deps = [d for d in ctx.attr.deps if LeanInfo in d]
    package = ctx.label.package
    module_set = {m: True for m in ctx.attr.modules}

    # 1. Name every source and declare its outputs.
    out_root = "_lean/" + ctx.label.name + "/"
    local = {}
    for src in ctx.files.srcs:
        name = module_name(src, package, ctx.attr.strip_prefix)
        if name in local:
            fail("Two sources map to module {}: {} and {}".format(name, local[name].src.short_path, src.short_path))
        base = out_root + name.replace(".", "/")
        is_module = name in module_set
        local[name] = struct(
            name = name,
            src = src,
            olean = ctx.actions.declare_file(base + ".olean"),
            ilean = ctx.actions.declare_file(base + ".ilean"),
            server = ctx.actions.declare_file(base + ".olean.server") if is_module else None,
            private = ctx.actions.declare_file(base + ".olean.private") if is_module else None,
            ir_sig = ctx.actions.declare_file(base + ".ir.sig") if is_module else None,
            ir = ctx.actions.declare_file(base + ".ir") if is_module else None,
            c = ctx.actions.declare_file(base + ".c"),
            h = ctx.actions.declare_file(base + ".h"),
        )

    # `modules` and `imports` usually come from scanning a whole directory, so they may name
    # files that `srcs` excludes; those entries are ignored.

    # 2. Everything from deps: Bazel-built modules go into importArts; prebuilt dirs into LEAN_PATH.
    dep_modules = depset(transitive = [d[LeanInfo].modules for d in lean_deps])
    dep_files = depset(transitive = [d[LeanInfo].files for d in lean_deps])
    prebuilt_path = depset(transitive = [d[LeanInfo].lean_path for d in lean_deps])
    dep_entries = [_setup_entry(m) for m in dep_modules.to_list()]

    lean_path = ":".join(prebuilt_path.to_list() + [tc.stdlib_path])
    env = {"LEAN_PATH": lean_path}

    edges = {name: [i for i in ctx.attr.imports.get(name, []) if i in local] for name in local}

    # 3. One action per module.
    for name, m in local.items():
        closure = [local[n] for n in _closure(edges[name], edges)]
        if name in [c.name for c in closure]:
            fail("Import cycle through module " + name)

        entries = dep_entries + [_setup_entry(c) for c in closure]
        setup = ctx.actions.declare_file(out_root + name.replace(".", "/") + ".setup.json")
        ctx.actions.write(setup, json.encode({
            "name": name,
            "isModule": False,
            "importArts": {e.name: e.arts for e in entries},
            "dynlibs": [],
            "plugins": [],
            "options": {},
        }))

        outputs = [m.olean, m.ilean, m.c]
        if m.server:
            outputs += [m.server, m.private, m.ir_sig, m.ir]

        local_inputs = []
        for c in closure:
            local_inputs.append(c.olean)
            if c.server:
                local_inputs += [c.server, c.private, c.ir_sig, c.ir]

        args = ctx.actions.args()
        args.add("--setup", setup)
        args.add("-o", m.olean)
        args.add("-i", m.ilean)
        args.add("-c", m.c)
        if ctx.attr.warnings_as_errors:
            args.add("-DwarningAsError=true")
        for k, v in ctx.attr.options.items():
            args.add("-D{}={}".format(k, v))
        args.add(m.src)

        ctx.actions.run(
            executable = tc.lean,
            arguments = [args],
            inputs = depset(
                [m.src, setup] + local_inputs,
                transitive = [dep_files, tc.files],
            ),
            outputs = outputs,
            env = env,
            mnemonic = "LeanCompile",
            progress_message = "Compiling Lean module " + name + " (%{label})",
        )

        # A C header declaring the module's @[export] functions and initializer.
        ctx.actions.run(
            executable = tc.lean,
            arguments = ["--run", ctx.file._gen_header.path, m.c.path, m.h.path, name],
            inputs = depset([ctx.file._gen_header, m.c], transitive = [tc.files]),
            outputs = [m.h],
            env = {"LEAN_PATH": tc.stdlib_path},
            mnemonic = "LeanCHeader",
            progress_message = "Generating C header for Lean module " + name + " (%{label})",
        )

    own = [
        struct(name = m.name, olean = m.olean, ilean = m.ilean, server = m.server, private = m.private, ir_sig = m.ir_sig, ir = m.ir)
        for m in local.values()
    ]
    own_files = []
    for m in own:
        own_files.append(m.olean)
        if m.server:
            own_files += [m.server, m.private, m.ir_sig, m.ir]

    return struct(
        lean_info = LeanInfo(
            modules = depset(own, transitive = [dep_modules]),
            files = depset(own_files, transitive = [dep_files]),
            lean_path = prebuilt_path,
            no_native = depset(transitive = [d[LeanInfo].no_native for d in lean_deps]),
        ),
        oleans = [m.olean for m in own] + [m.ilean for m in own],
        own_files = own_files + [m.ilean for m in own],
        c_files = [m.c for m in local.values()],
        headers = [m.h for m in local.values()],
        # `#include "Foo/Bar.h"` for module Foo.Bar.
        include_dir = ctx.bin_dir.path + "/" + (package + "/" if package else "") + out_root.rstrip("/"),
    )

def _cc_deps(ctx):
    return [d[CcInfo] for d in ctx.attr.deps if CcInfo in d]

def _compile_c(ctx, out):
    """`out` needs c_files, headers and include_dir (None for no headers)."""
    return _compile_c_files(ctx, out.c_files, out.headers, [out.include_dir] if out.include_dir else [])

def _compile_c_files(ctx, c_files, headers, includes):
    """Compiles Lean's C output with the C toolchain; returns (CcInfo, toolchain, features) or Nones."""
    cc_toolchain = find_cc_toolchain(ctx, mandatory = False)
    if not cc_toolchain:
        return None, None, None
    features = cc_common.configure_features(
        ctx = ctx,
        cc_toolchain = cc_toolchain,
        requested_features = ctx.features,
        unsupported_features = ctx.disabled_features,
    )
    runtime = ctx.attr._runtime[CcInfo]
    deps = [runtime] + _cc_deps(ctx)
    compilation_context, outputs = cc_common.compile(
        name = ctx.label.name,
        actions = ctx.actions,
        feature_configuration = features,
        cc_toolchain = cc_toolchain,
        srcs = c_files,
        public_hdrs = headers,
        includes = includes,
        compilation_contexts = [runtime.compilation_context],
        user_compile_flags = _LEAN_COPTS + ctx.attr.copts,
    )
    linking_context, _ = cc_common.create_linking_context_from_compilation_outputs(
        name = ctx.label.name,
        actions = ctx.actions,
        feature_configuration = features,
        cc_toolchain = cc_toolchain,
        compilation_outputs = outputs,
        linking_contexts = [d.linking_context for d in deps],
        # Static only: not every C toolchain can link shared libraries (Apple's can't here).
        disallow_dynamic_library = True,
    )
    cc_info = cc_common.merge_cc_infos(
        direct_cc_infos = [CcInfo(compilation_context = compilation_context, linking_context = linking_context)],
        cc_infos = deps,
    )
    return cc_info, cc_toolchain, features

def _lean_library_impl(ctx):
    out = _compile_lean(ctx)
    providers = [
        DefaultInfo(files = depset(out.oleans)),
        out.lean_info,
        OutputGroupInfo(all_files = depset(out.own_files), c_files = depset(out.c_files), c_headers = depset(out.headers)),
    ]
    cc_info, _, _ = _compile_c(ctx, out)
    if cc_info:
        providers.append(cc_info)
    return providers

def _lean_binary_impl(ctx):
    out = _compile_lean(ctx)
    cc_info, cc_toolchain, features = _compile_c(ctx, out)
    if not cc_info:
        fail("lean_binary needs a C/C++ toolchain for the target platform")
    if not ctx.attr._runtime[LeanRuntimeInfo].available:
        fail("{}: Lean ships no runtime libraries for the target platform, so it can't be linked.".format(ctx.label))

    # Prebuilt Lake packages are linked from the C files Lake wrote next to their oleans;
    # a package without them can't be.
    missing = out.lean_info.no_native.to_list()
    if missing:
        fail(("{} depends on prebuilt Lake packages without C code ({}), so they can't be linked. " +
              "Build the package from source (lean.lake_packages(source_build = ...)), which " +
              "writes it, or with lean_library.").format(
            ctx.label,
            ", ".join(missing),
        ))

    linking = cc_common.link(
        name = ctx.label.name,
        actions = ctx.actions,
        feature_configuration = features,
        cc_toolchain = cc_toolchain,
        linking_contexts = [cc_info.linking_context],
        user_link_flags = ctx.attr.linkopts,
        output_type = "executable",
    )
    exe = linking.executable
    return [
        DefaultInfo(
            files = depset([exe]),
            executable = exe,
            runfiles = ctx.runfiles(files = ctx.files.data),
        ),
        RunEnvironmentInfo(environment = ctx.attr.env),
        OutputGroupInfo(c_files = depset(out.c_files)),
    ]

_COMMON_ATTRS = {
    "srcs": attr.label_list(allow_files = [".lean"]),
    "deps": attr.label_list(
        providers = [[LeanInfo], [CcInfo]],
        doc = "Lean libraries, and C/C++ libraries (`cc_library`) implementing `@[extern]` functions.",
    ),
    "strip_prefix": attr.string(doc = "Directory, relative to the package, that acts as the module root."),
    "imports": attr.string_list_dict(doc = "Module name -> imported module names."),
    "modules": attr.string_list(
        doc = "Modules whose header starts with `module` (Lean module system). Their extra outputs " +
              "(.olean.server, .olean.private, .ir.sig, .ir) are declared.",
    ),
    "options": attr.string_dict(doc = "Extra `-D name=value` options for every module."),
    "warnings_as_errors": attr.bool(default = False, doc = "Pass `-DwarningAsError=true` (`lake build --wfail`)."),
    "copts": attr.string_list(doc = "Extra flags for compiling the C code Lean generates."),
    "_runtime": attr.label(default = "//lean:runtime", providers = [CcInfo]),
    "_gen_header": attr.label(default = "//lean/private:gen_header.lean", allow_single_file = True, cfg = "exec"),
}

_BINARY_ATTRS = _COMMON_ATTRS | {
    "linkopts": attr.string_list(doc = "Extra linker flags."),
    "data": attr.label_list(allow_files = True),
    "env": attr.string_dict(doc = "Environment for `bazel run` / `bazel test`."),
}

lean_binary = rule(
    implementation = _lean_binary_impl,
    doc = """Links Lean modules into a native executable with the C/C++ toolchain.

Exactly one module in `srcs` or `deps` must define `main`. Lean's C output is compiled and
linked with whatever C/C++ toolchain Bazel resolves for the target platform, against the Lean
runtime for that platform, so `--platforms` cross-compiles.""",
    attrs = _BINARY_ATTRS,
    executable = True,
    toolchains = [_TOOLCHAIN] + use_cc_toolchain(mandatory = False),
    fragments = ["cpp"],
)

lean_test = rule(
    implementation = _lean_binary_impl,
    doc = "A `lean_binary` run by `bazel test`. The test passes when `main` exits with 0.",
    attrs = _BINARY_ATTRS,
    test = True,
    toolchains = [_TOOLCHAIN] + use_cc_toolchain(mandatory = False),
    fragments = ["cpp"],
)

lean_library = rule(
    implementation = _lean_library_impl,
    doc = """Compiles Lean modules, one Bazel action per module.

Module names come from each file's path relative to the package (minus `strip_prefix`).
Intra-library imports are given by `imports` (usually from `lean.imports()`); imports of
modules not in `srcs` are resolved from `deps`.

Each module's C code is also generated, and compiled with the C/C++ toolchain when a
`lean_binary` or `lean_test` links the library (the library then provides `CcInfo`).
C code that depends on the library can `#include "Foo/Bar.h"` for module `Foo.Bar`: a
generated header declaring the module's `@[export]` functions and its initializer.
Builds that only need oleans never run the C compiler.""",
    attrs = _COMMON_ATTRS,
    toolchains = [_TOOLCHAIN] + use_cc_toolchain(mandatory = False),
    fragments = ["cpp"],
)

def _lean_prebuilt_library_impl(ctx):
    deps = [d[LeanInfo] for d in ctx.attr.deps if LeanInfo in d]
    root = "/".join([p for p in [ctx.label.workspace_root, ctx.label.package, ctx.attr.root] if p])
    own_path = [root] if ctx.attr.root else []
    no_native = [str(ctx.label)] if ctx.files.srcs and not ctx.files.c_srcs else []
    files = depset(ctx.files.srcs, transitive = [d.files for d in deps])
    providers = [
        DefaultInfo(files = depset(ctx.files.srcs)),
        LeanInfo(
            modules = depset(transitive = [d.modules for d in deps]),
            files = files,
            lean_path = depset(own_path, transitive = [d.lean_path for d in deps]),
            no_native = depset(no_native, transitive = [d.no_native for d in deps]),
        ),
    ]

    # Lazy like lean_library: these compile only when a lean_binary links the package.
    cc_info, _, _ = _compile_c_files(ctx, ctx.files.c_srcs, [], [])
    if cc_info:
        providers.append(cc_info)
    return providers

lean_prebuilt_library = rule(
    implementation = _lean_prebuilt_library_impl,
    doc = """Already-built oleans under `root`, which is added to LEAN_PATH of importing actions.

`srcs` lists the files Lean reads (`.olean`, `.olean.server`, `.olean.private`, `.ir`,
`.ir.sig`) individually, never as a directory, so remote caching and execution see each one.

`c_srcs` is the C code Lake generated for the same modules (`.lake/build/ir`). It is
compiled with the C/C++ toolchain only when a `lean_binary` links the package.""",
    attrs = {
        "root": attr.string(doc = "Directory, relative to this package, that holds `srcs`' module tree."),
        "srcs": attr.label_list(allow_files = True, doc = "The prebuilt files under `root`."),
        "c_srcs": attr.label_list(allow_files = [".c"], doc = "Lake's generated C for these modules."),
        "deps": attr.label_list(
            providers = [[LeanInfo], [CcInfo]],
            doc = "Packages these modules import, and C libraries they need.",
        ),
        "copts": attr.string_list(doc = "Extra flags for compiling `c_srcs`."),
        "_runtime": attr.label(default = "//lean:runtime", providers = [CcInfo]),
    },
    toolchains = use_cc_toolchain(mandatory = False),
    fragments = ["cpp"],
)
