//! The triangles of each mesh the 3D view picks against, loaded through the assets the first time a
//! click is tested against it (`engine.Assets.loadMeshTriangles`) and held until the assets reload or the
//! project closes (`forgetAll`). One that cannot be loaded — not built yet, its file broken — is said once
//! and not tried again until then.

const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");

const math = engine.math;
const MeshHandle = engine.asset.MeshHandle;
const log = std.log.scoped(.editor);

const MeshTriangles = @This();

allocator: std.mem.Allocator,
/// Each mesh asked for: the assets its triangles were loaded through, which they are given back to, or
/// `null` for one that could not be loaded.
held: std.AutoHashMapUnmanaged(MeshHandle, ?engine.Assets) = .empty,

pub fn init(allocator: std.mem.Allocator) MeshTriangles {
    return .{ .allocator = allocator };
}

pub fn deinit(self: *MeshTriangles) void {
    self.forgetAll();
    self.held.deinit(self.allocator);
}

/// Every load given back and every refusal forgotten — the assets reloaded, another project opened — so
/// each mesh is loaded again when it is next asked for.
pub fn forgetAll(self: *MeshTriangles) void {
    var it = self.held.iterator();
    while (it.next()) |entry| if (entry.value_ptr.*) |assets| assets.unloadMeshTriangles(entry.key_ptr.*);
    self.held.clearRetainingCapacity();
}

/// The triangles of `handle`, loaded through `assets` the first time they are asked for; `null` for a mesh
/// whose triangles cannot be loaded, which is logged once.
pub fn find(self: *MeshTriangles, assets: engine.Assets, handle: MeshHandle) std.mem.Allocator.Error!?engine.Assets.MeshTriangles {
    const slot = try self.held.getOrPut(self.allocator, handle);
    if (!slot.found_existing) {
        assets.loadMeshTriangles(handle) catch |err| switch (err) {
            error.OutOfMemory => |e| {
                _ = self.held.remove(handle);
                return e;
            },
            else => {
                log.warn("mesh {f}: cannot load its triangles to pick it ({t}); it is picked by nothing until the assets reload", .{ handle, err });
                slot.value_ptr.* = null;
                return null;
            },
        };
        slot.value_ptr.* = assets;
    }
    const loaded = slot.value_ptr.* orelse return null;
    return loaded.meshTriangles(handle);
}

/// Assets serving a few meshes' triangles from memory, counting their loads and unloads, for a test of
/// what picks by them.
pub const testing = if (builtin.is_test) struct {
    pub const quad: MeshHandle = .fromInt(0x00000000_0000_4000_8000_0000000000a1);
    pub const triangle: MeshHandle = .fromInt(0x00000000_0000_4000_8000_0000000000a2);

    /// `quad`: a square one unit a side in the plane z = 0, facing -z.
    const quad_triangles: engine.Assets.MeshTriangles = .{
        .positions = &.{ .{ .x = -0.5, .y = -0.5, .z = 0 }, .{ .x = 0.5, .y = -0.5, .z = 0 }, .{ .x = 0.5, .y = 0.5, .z = 0 }, .{ .x = -0.5, .y = 0.5, .z = 0 } },
        .indices = &.{ 0, 1, 2, 2, 3, 0 },
        .submeshes = &.{.{ .first_index = 0, .index_count = 6, .bounds = quad_box }},
        .bounds = quad_box,
    };
    const quad_box: math.AABB3f = .{ .min = .{ .x = -0.5, .y = -0.5, .z = 0 }, .max = .{ .x = 0.5, .y = 0.5, .z = 0 } };
    /// `triangle`: its right angle at the origin, its box the square from 0 to 1 — half of it empty.
    const triangle_triangles: engine.Assets.MeshTriangles = .{
        .positions = &.{ .{ .x = 0, .y = 0, .z = 0 }, .{ .x = 1, .y = 0, .z = 0 }, .{ .x = 0, .y = 1, .z = 0 } },
        .indices = &.{ 0, 1, 2 },
        .submeshes = &.{.{ .first_index = 0, .index_count = 3, .bounds = triangle_box }},
        .bounds = triangle_box,
    };
    const triangle_box: math.AABB3f = .{ .min = .{ .x = 0, .y = 0, .z = 0 }, .max = .{ .x = 1, .y = 1, .z = 0 } };

    /// Serves `quad` and `triangle`, and refuses any other mesh as the manifest lacking it.
    pub const Served = struct {
        loads: u32 = 0,
        unloads: u32 = 0,

        pub fn assets(self: *Served) engine.Assets {
            return .{ .ctx = self, .vtab = &vtab };
        }

        const vtab = @import("../assets/assets_overlay.zig").fake(struct {
            pub fn loadMeshTriangles(ctx: *anyopaque, handle: MeshHandle) engine.Assets.Error!void {
                if (findServed(handle) == null) return error.AssetNotFound;
                from(ctx).loads += 1;
            }
            pub fn meshTriangles(_: *anyopaque, handle: MeshHandle) ?engine.Assets.MeshTriangles {
                return findServed(handle);
            }
            pub fn unloadMeshTriangles(ctx: *anyopaque, _: MeshHandle) void {
                from(ctx).unloads += 1;
            }
        });

        fn from(ctx: *anyopaque) *Served {
            return @ptrCast(@alignCast(ctx));
        }

        fn findServed(handle: MeshHandle) ?engine.Assets.MeshTriangles {
            if (handle.eql(quad)) return quad_triangles;
            if (handle.eql(triangle)) return triangle_triangles;
            return null;
        }
    };
} else @compileError("MeshTriangles.testing is for test builds");

test "a mesh's triangles are loaded once and held, one that cannot be is said once, and every load is given back" {
    var served: testing.Served = .{};
    var triangles: MeshTriangles = .init(std.testing.allocator);
    defer triangles.deinit();
    const found = (try triangles.find(served.assets(), testing.quad)).?;
    try std.testing.expectEqual(@as(usize, 6), found.indices.len);
    _ = try triangles.find(served.assets(), testing.quad);
    try std.testing.expectEqual(@as(u32, 1), served.loads);

    const level = std.testing.log_level;
    std.testing.log_level = .err;
    const unbuilt: MeshHandle = .fromInt(0x00000000_0000_4000_8000_0000000000a3);
    try std.testing.expectEqual(@as(?engine.Assets.MeshTriangles, null), try triangles.find(served.assets(), unbuilt));
    std.testing.log_level = level;
    // Said once: the second ask tries nothing, and logs nothing at a level that would show.
    try std.testing.expectEqual(@as(?engine.Assets.MeshTriangles, null), try triangles.find(served.assets(), unbuilt));

    triangles.forgetAll();
    try std.testing.expectEqual(served.loads, served.unloads);
    _ = try triangles.find(served.assets(), testing.quad);
    try std.testing.expectEqual(@as(u32, 2), served.loads);
}

test "out of memory, nothing is recorded, so the next ask loads the mesh" {
    var served: testing.Served = .{};
    var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = 0 });
    var triangles: MeshTriangles = .init(failing.allocator());
    defer triangles.deinit();
    try std.testing.expectError(error.OutOfMemory, triangles.find(served.assets(), testing.quad));
    try std.testing.expectEqual(@as(u32, 0), served.loads);
    triangles.allocator = std.testing.allocator;
    try std.testing.expect((try triangles.find(served.assets(), testing.quad)) != null);
}
