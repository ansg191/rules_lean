# Remote execution test

Runs every action, tests included, on a local [NativeLink](https://github.com/TraceMachina/nativelink)
worker: a Linux arm64 container that sees only the inputs Bazel uploads. A rule that reads an
undeclared file, or passes a directory Bazel can't hash, fails here.

```sh
docker build -t rules-lean-rbe tests/remote
docker run -d --name rules-lean-rbe -p 50051:50051 rules-lean-rbe

bazel test //... --config=rbe-local
(cd examples/packed_ptr && bazel test //... --config=rbe-local)

docker rm -f rules-lean-rbe
```

`//tests/remote:linux_aarch64_rbe` is both the execution and target platform. On an x86_64
host, Docker runs the worker under emulation, which works but is slow.
