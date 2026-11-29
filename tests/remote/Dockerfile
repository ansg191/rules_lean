# A one-node NativeLink (CAS, action cache, scheduler and worker) on plain Debian, so remote
# actions see only what Bazel uploads plus the base system. arm64 only: the binary path below
# is the arm64 image's. Used by `--config=rbe-local`; see README.md.
FROM --platform=linux/arm64 ghcr.io/tracemachina/nativelink:v1.9.0@sha256:581034ad4a180951f98585b0355922c8d5a4bc5b22fd6936517f1cd371302737 AS nativelink
FROM --platform=linux/arm64 debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e
COPY --from=nativelink /nix/store/q66ddzfqp04z3zs4l3rlhysj0xcx4gk8-nativelink-aarch64-unknown-linux-musl-1.9.0/bin/nativelink /usr/local/bin/nativelink
COPY nativelink.json5 /etc/nativelink.json5
ENTRYPOINT ["/usr/local/bin/nativelink", "/etc/nativelink.json5"]
