"""`charon_llbc`: runs Charon on a rules_rs / rules_rust library."""

load("@rules_rust//rust:rust_common.bzl", "rust_common")
load("@rules_rust//rust/private:providers.bzl", "BuildInfo")
load("@rules_rust//rust/private:rustc.bzl", "add_crate_link_flags")

_AENEAS_TOOLCHAIN = "//aeneas:toolchain_type"
_RUST_TOOLCHAIN = "@rules_rust//rust:toolchain_type"
_CHANNEL = str(Label("@rules_rust//rust/toolchain/channel:channel"))

CharonCrateAttrsInfo = provider(
    doc = "Rule attributes of a Rust crate that CrateInfo does not carry.",
    fields = ["crate_features", "rustc_flags", "build_info"],
)

def _crate_attrs_aspect_impl(_target, ctx):
    # A crate's build script is the `cargo_build_script` among its deps (as rules_rust finds it).
    build_info = None
    for dep in getattr(ctx.rule.attr, "deps", []):
        if BuildInfo in dep:
            build_info = dep[BuildInfo]
    return [CharonCrateAttrsInfo(
        crate_features = getattr(ctx.rule.attr, "crate_features", []),
        rustc_flags = getattr(ctx.rule.attr, "rustc_flags", []),
        build_info = build_info,
    )]

_crate_attrs_aspect = aspect(implementation = _crate_attrs_aspect_impl)

def _nightly_transition_impl(_settings, _attr):
    return {_CHANNEL: "nightly"}

# The whole rule runs with the nightly channel so that (a) its Rust toolchain is the nightly
# charon-driver links against and (b) the crate's dependencies are compiled by that same
# rustc, which `--extern` requires.
nightly_transition = transition(
    implementation = _nightly_transition_impl,
    inputs = [],
    outputs = [_CHANNEL],
)

def _find_driver_libdir(rust_tc):
    for f in rust_tc.rustc_lib.to_list():
        if f.basename.startswith("librustc_driver-"):
            return f.dirname
    fail("No librustc_driver-* in the Rust toolchain's rustc_lib")

def _charon_llbc_impl(ctx):
    rust_tc = ctx.toolchains[_RUST_TOOLCHAIN]
    tc = ctx.toolchains[_AENEAS_TOOLCHAIN].aeneas
    want = tc.rust_nightly
    if rust_tc.channel != "nightly" or rust_tc.iso_date != want:
        fail(("Charon from this Aeneas release links against Rust nightly-{}, but the resolved Rust " +
              "toolchain is {} {}. Register `toolchains.toolchain(version = \"nightly/{}\")` from rules_rs.").format(
            want,
            rust_tc.channel,
            rust_tc.iso_date or rust_tc.version,
            want,
        ))

    crate = ctx.attr.crate
    crate_info = crate[rust_common.crate_info]
    dep_info = crate[rust_common.dep_info]
    extra = crate[CharonCrateAttrsInfo]
    out = ctx.actions.declare_file(ctx.attr.out or (crate_info.name + ".llbc"))

    args = ctx.actions.args()
    args.add("--preset=" + ctx.attr.preset)

    # Charon's default builds a MIR standard library with `cargo miri setup`, which needs
    # the network and a writable rustup home; use the toolchain's sysroot instead.
    args.add("--sysroot=default")
    if ctx.attr.start_from:
        args.add_joined(ctx.attr.start_from, join_with = ",", format_joined = "--start-from=%s")
    args.add_all(ctx.attr.include, format_each = "--include=%s")
    args.add_all(ctx.attr.opaque, format_each = "--opaque=%s")
    args.add_all(ctx.attr.exclude, format_each = "--exclude=%s")
    args.add_all(ctx.attr.charon_args)
    args.add("--dest-file", out)
    args.add("--")

    # rustc arguments, mirroring what rules_rust compiles the crate with.
    args.add(crate_info.root)
    args.add("--crate-name=" + crate_info.name)
    args.add("--crate-type=" + ("lib" if crate_info.type == "rlib" else crate_info.type))
    args.add("--edition=" + crate_info.edition)
    args.add("--target=" + rust_tc.target_flag_value)
    args.add("--sysroot=" + rust_tc.sysroot)
    args.add_all(extra.crate_features, format_each = "--cfg=feature=\"%s\"")
    args.add_all(extra.rustc_flags)
    add_crate_link_flags(args, dep_info)

    driver_libdir = _find_driver_libdir(rust_tc)
    env = dict(crate_info.rustc_env)
    env.update({
        "CHARON": tc.charon.path,
        "CHARON_RUSTC_DIR": rust_tc.rustc.dirname,
        "CHARON_LIB_DIR": driver_libdir,
    })

    # Build-script outputs, passed the way rules_rust's process wrapper passes them to rustc:
    # OUT_DIR, `cargo:rustc-env` (an env file) and `cargo:rustc-cfg`/flags (an args file),
    # with `${pwd}` standing for the exec root.
    build_inputs = []
    bi = extra.build_info
    if bi:
        if bi.out_dir:
            env["CHARON_BUILD_OUT_DIR"] = bi.out_dir.path
            build_inputs.append(bi.out_dir)
        if bi.rustc_env:
            env["CHARON_BUILD_ENV_FILE"] = bi.rustc_env.path
            build_inputs.append(bi.rustc_env)
        if bi.flags:
            env["CHARON_BUILD_FLAGS_FILE"] = bi.flags.path
            build_inputs.append(bi.flags)

    ctx.actions.run(
        executable = ctx.executable._wrapper,
        arguments = [args],
        inputs = depset(
            [crate_info.root] + build_inputs,
            transitive = [
                crate_info.srcs,
                crate_info.compile_data,
                dep_info.transitive_crate_outputs,
                rust_tc.all_files,
                tc.files,
            ] + ([bi.compile_data] if bi else []),
        ),
        outputs = [out],
        env = env,
        mnemonic = "CharonLlbc",
        progress_message = "Translating %{label} to LLBC with Charon",
    )
    return [DefaultInfo(files = depset([out]))]

charon_llbc = rule(
    implementation = _charon_llbc_impl,
    doc = """Translates a Rust library to LLBC with `charon rustc`.

The rule and the crate are built with the Rust nightly the Aeneas release pins, so the
`aeneas` module registers that toolchain. A `cargo_build_script` among the crate's deps is
honoured like rustc does: `OUT_DIR`, `cargo:rustc-env` and `cargo:rustc-cfg`/flags.""",
    attrs = {
        "crate": attr.label(
            mandatory = True,
            providers = [rust_common.crate_info],
            aspects = [_crate_attrs_aspect],
            doc = "A `rust_library` target.",
        ),
        "out": attr.string(doc = "Output file name; defaults to `<crate_name>.llbc`."),
        "preset": attr.string(default = "aeneas"),
        "start_from": attr.string_list(doc = "Items to start translation from, e.g. `crate::bits`."),
        "include": attr.string_list(),
        "opaque": attr.string_list(),
        "exclude": attr.string_list(),
        "charon_args": attr.string_list(doc = "Extra Charon options (before `--`)."),
        "_wrapper": attr.label(default = "//aeneas/private:charon_wrapper", executable = True, cfg = "exec"),
        "_allowlist_function_transition": attr.label(default = "@bazel_tools//tools/allowlists/function_transition_allowlist"),
    },
    cfg = nightly_transition,
    toolchains = [_AENEAS_TOOLCHAIN, _RUST_TOOLCHAIN],
)
