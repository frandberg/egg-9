const backend = @import("backend.zig");
pub const Backend = backend.Backend;
pub const Loader = @import("Loader.zig");

test {
    // Zig only collects tests from files the root pulls in. Without this the `vulkan_api` test binary
    // builds, reports success and runs nothing — the same block `core/root.zig` carries.
    _ = @import("Resources/OffscreenRunTable.zig");
}
