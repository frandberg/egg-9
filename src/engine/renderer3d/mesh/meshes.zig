//! Meshes, drawn: the `Mesh` component, and the `DetailMap` it may lay over its surface.

pub const Mesh = @import("Mesh.zig");
pub const DetailMap = @import("DetailMap.zig");

test {
    _ = @import("Mesh.zig");
    _ = @import("DetailMap.zig");
    _ = @import("MeshSet.zig");
    _ = @import("Detail.zig");
}
