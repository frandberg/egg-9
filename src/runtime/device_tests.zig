//! The runtime's device tests: what it provides that only a device shows — a headless canvas's
//! offscreen target, drawn into and captured. Run by `zig build test-gpu` on the GPU backend, imported
//! as `gpu_backend`. A root of its own, as `tests.zig` is, because the `runtime` module is a per-app
//! template no test can instantiate; it names only the files needing a device, every other being
//! `tests.zig`'s.

test {
    _ = @import("presentation/headless_test.zig");
}
