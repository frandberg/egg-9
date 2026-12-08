//! The renderer's meshes: each a `Mesh` placed by its entity, in a group, reached by a handle
//! (`Renderer3D.addMesh`). Kept ready to draw: the loaded mesh and each of its materials as the forward
//! pass reads it, resolved once when added, and its placement's normal matrix made when it moves. Each
//! submesh is culled by its own box.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const utils = @import("utils");
const asset = @import("asset");

const Gpu = core.Gpu;
const Renderer3D = @import("../Renderer3D.zig");
const DrawList = @import("../DrawList.zig");
const ClusterList = @import("../ClusterList.zig");
const Samplers = @import("../Samplers.zig");
const AssetSet = @import("../../assets/AssetSet.zig");
const culling = @import("../../render_parts/culling.zig");
const Mesh = @import("Mesh.zig");
const Detail = @import("Detail.zig");

const MeshSet = @This();

/// A drawn mesh's identity in the renderer — not the asset it draws (`asset.MeshHandle`).
pub const Handle = utils.SlotHandle(.mesh_instance);

const Entry = struct {
    group: Renderer3D.Group,
    visible: bool = true,
    /// Borrowed from the asset set the mesh was added through, which holds it while it is drawn.
    mesh: core.Assets.Mesh,
    cast_shadows: bool,
    /// One per material of its layout, in its order.
    materials: []DrawList.Material,
    /// Where its entity is, as it was handed over.
    placement: math.Mat4f,
    placed: Placed,
    /// What its clusters are read through, for a mesh that has them.
    cluster_addresses: ?ClusterAddresses,
};

/// A clustered mesh's buffers by address: its vertices, its clusters, its indices from where a
/// cluster's `first_index` counts, and its cluster triangles from where `first_triangle` counts
/// (`core.Assets.Mesh.Clusters`).
const ClusterAddresses = struct {
    vertices: u64,
    clusters: u64,
    indices: u64,
    triangles: u64,
};

/// What a placement makes of a mesh's normals and windings.
const Placed = struct {
    normal_matrix: [3][4]f32,
    /// A negative determinant: its triangles are turned round.
    mirrored: bool,
    /// Its largest scale: what a length in the mesh is at most in the world.
    scale: f32,

    fn of(placement: math.Mat4f) Placed {
        const columns: [3]math.Vec3f = .{ column(placement, 0), column(placement, 1), column(placement, 2) };
        const Vector = math.Vector;
        const cofactors: [3]math.Vec3f = .{ Vector.cross3(columns[1], columns[2]), Vector.cross3(columns[2], columns[0]), Vector.cross3(columns[0], columns[1]) };
        const determinant = Vector.dot(columns[0], cofactors[0]);
        const sign: f32 = if (determinant < 0) -1 else 1;
        var normal_matrix: [3][4]f32 = undefined;
        for (&normal_matrix, cofactors) |*out, cofactor| out.* = .{ cofactor.x * sign, cofactor.y * sign, cofactor.z * sign, 0 };
        normal_matrix[0][3] = sign;
        var scale: f32 = 0;
        for (columns) |axis| scale = @max(scale, math.Vector.length(axis));
        return .{ .normal_matrix = normal_matrix, .mirrored = determinant < 0, .scale = scale };
    }
};

fn column(matrix: math.Mat4f, index: usize) math.Vec3f {
    return .{ .x = matrix[index][0], .y = matrix[index][1], .z = matrix[index][2] };
}

allocator: std.mem.Allocator,
entries: utils.SlotMap(.mesh_instance, Entry),

pub fn init(allocator: std.mem.Allocator) MeshSet {
    return .{ .allocator = allocator, .entries = .init(allocator) };
}

pub fn deinit(self: *MeshSet) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| self.allocator.free(entry.value.materials);
    self.entries.deinit();
}

/// What `add` fails with: loading the mesh and its detail map's textures, resolving its textures and
/// samplers on the device, and a detail map whose size is not positive (`error.DetailMapSizeInvalid`).
pub const AddError = core.Assets.Error || Gpu.Context.Error || error{DetailMapSizeInvalid};

/// `mesh` added to `group` at `placement`, its asset and its detail map's textures loaded into
/// `assets` if they were not, which must hold them while it is drawn; its materials resolved through
/// `samplers`.
pub fn add(self: *MeshSet, gpu: Gpu.Context, samplers: *Samplers, assets: *AssetSet, group: Renderer3D.Group, mesh: Mesh, placement: math.Mat4f) AddError!Handle {
    var detail: [4]u32 = .{ DrawList.Material.no_texture, DrawList.Material.no_texture, 0, 0 };
    var detail_factors: [4]f32 = .{ 1, 0, 0, 0 };
    if (mesh.detail_map) |detail_map| {
        if (!(detail_map.size > 0) or !std.math.isFinite(detail_map.size)) return error.DetailMapSizeInvalid;
        for ([_]?asset.TextureHandle{ detail_map.color, detail_map.normal }, 0..) |maybe, at| {
            const handle = maybe orelse continue;
            const texture = try assets.loadTexture(handle);
            detail[at] = try gpu.textureIndex(texture.handle);
            detail[at + 2] = try samplers.findIndex(self.allocator, gpu, .{ .filter = texture.filter, .wrap_u = .repeat, .wrap_v = .repeat });
        }
        detail_factors = .{ 1 / detail_map.size, std.math.clamp(detail_map.strength, 0, 1), 0, 0 };
    }
    const loaded = try assets.loadMesh(mesh.mesh);
    const materials = try self.allocator.alloc(DrawList.Material, loaded.layout.materials.len);
    errdefer self.allocator.free(materials);
    for (materials, loaded.layout.materials) |*out, material| {
        out.* = .{
            .base_color = material.base_color,
            .emissive_cutoff = material.emissive ++ [_]f32{material.alpha_cutoff},
            .factors = .{ material.metallic, material.roughness, material.normal_scale, material.occlusion_strength },
            .textures = undefined,
            .more_textures = .{ undefined, if (material.double_sided) DrawList.Material.flag_double_sided else 0, 0, 0 },
            .samplers = .{ 0, 0, 0, 0 },
            .more_samplers = .{ 0, 0, 0, 0 },
            .detail = detail,
            .detail_factors = detail_factors,
        };
        const slots = [_]?u32{ material.base_color_texture, material.metallic_roughness_texture, material.normal_texture, material.occlusion_texture, material.emissive_texture };
        for (slots, 0..) |slot, at| {
            const index = slot orelse {
                setSlot(out, at, DrawList.Material.no_texture, 0);
                continue;
            };
            setSlot(out, at, try gpu.textureIndex(loaded.textures[index]), try samplers.findIndex(self.allocator, gpu, .of(loaded.layout.textures[index])));
        }
    }
    const cluster_addresses: ?ClusterAddresses = if (loaded.clusters) |clusters| addresses: {
        const base = try gpu.gpuAddress(clusters.buffer);
        // The indices follow the clusters, from the lowest a cluster names.
        const indices_start = base + @as(u64, loaded.layout.cluster_count) * @sizeOf(asset.MeshLayout.Cluster);
        break :addresses .{
            .vertices = try gpu.gpuAddress(loaded.vertices),
            .clusters = base,
            .indices = indices_start -% @as(u64, clusters.indices_from) * @sizeOf(u32),
            .triangles = base + clusters.triangles_offset,
        };
    } else null;
    return self.entries.create(.{ .group = group, .mesh = loaded, .cast_shadows = mesh.cast_shadows, .materials = materials, .placement = placement, .placed = .of(placement), .cluster_addresses = cluster_addresses });
}

/// The texture slot `at` — base color, metallic-roughness, normal, occlusion, emissive — set.
fn setSlot(material: *DrawList.Material, at: usize, texture: u32, sampler: u32) void {
    if (at < 4) {
        material.textures[at] = texture;
        material.samplers[at] = sampler;
    } else {
        material.more_textures[0] = texture;
        material.more_samplers[0] = sampler;
    }
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *MeshSet, handle: Handle) void {
    const entry = self.entries.take(handle) catch |err| {
        std.log.scoped(.engine).err("remove of mesh {f}: {t}", .{ handle, err });
        return;
    };
    self.allocator.free(entry.materials);
}

/// Every mesh of `group` removed.
pub fn removeGroup(self: *MeshSet, group: Renderer3D.Group) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| if (entry.value.group.eql(group)) {
        self.allocator.free(entry.value.materials);
        self.entries.destroy(entry.handle);
    };
}

/// Where the mesh is, as last handed over; `null` once it is removed.
pub fn transform(self: *const MeshSet, handle: Handle) ?math.Mat4f {
    return (self.entries.get(handle) orelse return null).placement;
}

/// The mesh moved to `placement`. Nothing for a removed one.
pub fn setTransform(self: *MeshSet, handle: Handle, placement: math.Mat4f) void {
    const entry = self.entries.get(handle) orelse return;
    entry.placement = placement;
    entry.placed = .of(placement);
}

/// The mesh drawn or not. Nothing for a removed one.
pub fn setVisible(self: *MeshSet, handle: Handle, visible: bool) void {
    (self.entries.get(handle) orelse return).visible = visible;
}

/// Which of a group's meshes `draw` records.
pub const Which = enum { all, casters };

/// `group`'s visible meshes — all, or those casting shadows — recorded into `list` for its next frame,
/// each submesh `view_projection` sees at the level `detail` chooses; or, given `clusters`, a submesh
/// with clusters into it, its record into `list`, for its clusters to be chosen on the GPU. How many
/// submeshes it culled.
pub fn draw(self: *const MeshSet, group: Renderer3D.Group, list: *DrawList, clusters: ?*ClusterList, view_projection: math.Mat4f, detail: Detail, which: Which) std.mem.Allocator.Error!u32 {
    var culled: u32 = 0;
    var it = self.entries.constIterator();
    while (it.next()) |found| {
        const entry = found.value;
        if (!entry.visible or !entry.group.eql(group)) continue;
        if (which == .casters and !entry.cast_shadows) continue;
        const layout = entry.mesh.layout;
        const model = entry.placement;
        for (layout.submeshes) |submesh| {
            if (!isSeen(view_projection, model, submesh.bounds)) {
                culled += 1;
                continue;
            }
            const material = layout.materials[submesh.material];
            const variant: DrawList.Variant = .{ .mask = material.alpha == .mask, .double_sided = material.double_sided, .mirrored = entry.placed.mirrored };
            var record: DrawList.Draw = .{ .model = @bitCast(model), .normal_matrix = entry.placed.normal_matrix, .material = entry.materials[submesh.material] };
            if (clusters) |cluster_list| if (submesh.clusters) |run| if (entry.cluster_addresses) |addresses| {
                try cluster_list.record(.{
                    .vertices = addresses.vertices,
                    .clusters = addresses.clusters,
                    .indices = addresses.indices,
                    .triangles = addresses.triangles,
                    .draw = try list.addRecord(record),
                    .list = variant.order(),
                    .first_cluster = run.first,
                    .cluster_count = run.count,
                    .scale = entry.placed.scale,
                });
                continue;
            };
            const chosen = detail.chooseLevel(submesh.levels, model, submesh.bounds);
            const level = submesh.levels[chosen];
            record.material.more_textures[2] = @intCast(chosen);
            try list.record(.{
                .variant = variant,
                .vertices = entry.mesh.vertices,
                .indices = entry.mesh.indices,
                .first_index = level.first_index,
                .index_count = level.index_count,
            }, record);
        }
    }
    return culled;
}

/// Whether any of `bounds`, placed by `model`, is in the view: its center and its three edges carried
/// into the world (`culling.isBoxVisible`).
fn isSeen(view_projection: math.Mat4f, model: math.Mat4f, bounds: @FieldType(@import("asset").MeshLayout.Submesh, "bounds")) bool {
    const min: @Vector(3, f32) = bounds.min;
    const max: @Vector(3, f32) = bounds.max;
    const center = (min + max) * @as(@Vector(3, f32), @splat(0.5));
    const extent = max - min;
    const placed = model[0] * @as(@Vector(4, f32), @splat(center[0])) + model[1] * @as(@Vector(4, f32), @splat(center[1])) + model[2] * @as(@Vector(4, f32), @splat(center[2])) + model[3];
    var axes: [3]math.Vec3f = undefined;
    inline for (&axes, 0..) |*axis, index| {
        const edge = model[index] * @as(@Vector(4, f32), @splat(extent[index]));
        axis.* = .{ .x = edge[0], .y = edge[1], .z = edge[2] };
    }
    return culling.isBoxVisible(view_projection, .{ .x = placed[0], .y = placed[1], .z = placed[2] }, axes);
}

test "a placement's normal matrix keeps a stretched normal square to its surface, and a mirror says so" {
    // x stretched by 2: a normal along (1, 1, 0) is carried to one along (1, 2, 0), up to its length.
    var stretched: math.Mat4f = math.Matrix.identity(4, f32);
    stretched[0][0] = 2;
    const placed: Placed = .of(stretched);
    const n = placed.normal_matrix;
    const carried = [3]f32{ n[0][0] + n[1][0], n[0][1] + n[1][1], n[0][2] + n[1][2] };
    try std.testing.expectApproxEqAbs(@as(f32, 2), carried[1] / carried[0], 1e-6);
    try std.testing.expect(!placed.mirrored);
    try std.testing.expectEqual(@as(f32, 1), n[0][3]);

    // Mirrored in x: the triangles turn round, the normal along +z stays along +z, and the sign says so.
    var mirrored: math.Mat4f = math.Matrix.identity(4, f32);
    mirrored[0][0] = -1;
    const flipped: Placed = .of(mirrored);
    try std.testing.expect(flipped.mirrored);
    try std.testing.expectEqual(@as(f32, 1), flipped.normal_matrix[2][2]);
    try std.testing.expectEqual(@as(f32, -1), flipped.normal_matrix[0][3]);
}

test "a submesh is kept while any of its box is in view, carried by its placement, and dropped once past an edge" {
    // A view of x and y from -1 to 1, z from 0 to 10.
    const view = math.makeOrthographic(-1, 1, -1, 1, 0, 10);
    const unit: @FieldType(@import("asset").MeshLayout.Submesh, "bounds") = .{ .min = .{ -0.5, -0.5, 1 }, .max = .{ 0.5, 0.5, 1 } };
    const at = struct {
        fn at(x: f32, scale_x: f32) math.Mat4f {
            return (math.Transform3D{ .position = .{ .x = x, .y = 0, .z = 0 }, .scale = .{ .x = scale_x, .y = 1, .z = 1 } }).mat4();
        }
    }.at;
    // Its left edge at 0.9, inside; at 1.1, wholly past the right edge.
    try std.testing.expect(isSeen(view, at(1.4, 1), unit));
    try std.testing.expect(!isSeen(view, at(1.6, 1), unit));
    // Stretched four times about x = 2, it reaches back to 0: its placement's scale counts.
    try std.testing.expect(isSeen(view, at(2, 4), unit));
    try std.testing.expect(!isSeen(view, at(3.1, 4), unit));
}
