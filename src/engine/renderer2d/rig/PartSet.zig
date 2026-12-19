//! The renderer's rigs: each a figure of parts — atlas sprites — drawn where its rig system posed them
//! and placed by its entity as a whole, in a group, reached by a handle (`Renderer2D.addRig`). Each part
//! is resolved once: a region part its quad in its own frame sized in pixels, a mesh part its triangles
//! and where each vertex samples its page. A pose hands each drawn part a matrix in the rig's frame, or
//! a mesh part each vertex's place there, and the placement takes the whole figure into the world, so
//! moving the entity re-places it without posing it again. Its parts are drawn in the pose's order at
//! one depth, the first behind, a mesh's triangles in its order, and rigs in the order they were added.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const utils = @import("utils");
const asset = @import("asset");

const Gpu = core.Gpu;
const Renderer2D = @import("../Renderer2D.zig");
const SpritePass = @import("../SpritePass.zig");
const AssetSet = @import("../../assets/AssetSet.zig");
const resolution = @import("../sprite/resolve.zig");

const PartSet = @This();

const log = std.log.scoped(.engine);

pub const Handle = utils.SlotHandle(.rig_parts);

/// A part a rig can draw: a sprite of an atlas, by name — its rectangle, or a mesh of its image.
pub const Part = struct {
    atlas: asset.AtlasHandle,
    sprite: []const u8,
    /// The sprite's image drawn as these triangles, each vertex placed by the pose, rather than as its
    /// rectangle; `null` for the rectangle. Copied at the add. The sprite must be neither trimmed nor
    /// rotated in its atlas (`error.RigMeshSpriteTrimmed`).
    mesh: ?Mesh = null,
};

/// A mesh part's triangles over its sprite's image.
pub const Mesh = struct {
    /// Each vertex's place on the sprite's image, in its pixels from the untrimmed sprite's top-left, y down.
    uvs: []const [2]f32,
    /// Triangles as three indices into uvs each, front facing either way (2D draws both sides).
    triangles: []const [3]u16,
};

/// A part drawn: which, its tint, and where — a region part's quad by a matrix, a mesh part's vertices
/// each by its place — in the rig's frame.
pub const PartPose = struct {
    part: u16,
    tint: math.Color = .white,
    shape: Shape,

    pub const Shape = union(enum) {
        /// A region part: the unit square's matrix in the rig's frame, the sprite's size in pixels
        /// taking it to the sprite.
        matrix: math.Mat4f,
        /// A mesh part: each vertex's position in the rig's frame (world units, before the rig's
        /// placement), as many as its mesh has uvs; the depth is the rig's placement's. Read during
        /// the call alone.
        vertices: []const math.Vec2f,
    };
};

/// A part as resolved at its add.
const Resolved = union(enum) {
    /// A region part's quad in its own frame, in pixels: its sprite's untrimmed size centered on the
    /// origin, trimmed and flipped as its atlas says.
    region: SpritePass.Placed,
    mesh: ResolvedMesh,
};

/// A mesh part as the sprite pass draws it, less where its vertices are.
const ResolvedMesh = struct {
    page: Gpu.Texture.Handle,
    normal_map: ?Gpu.Texture.Handle,
    filter: Gpu.Sampler.Filter,
    /// Where each vertex samples the page, normalized: its place on the sprite's image taken into the
    /// sprite's rect in its page. Owned.
    texcoords: []math.Vec2f,
    /// The mesh's triangles, copied. Owned.
    triangles: [][3]u16,

    fn deinit(mesh: ResolvedMesh, allocator: std.mem.Allocator) void {
        allocator.free(mesh.texcoords);
        allocator.free(mesh.triangles);
    }
};

/// A part as posed, in the rig's frame.
const Posed = union(enum) {
    /// A region part's quad, its tint the pose's.
    quad: SpritePass.Placed,
    /// A mesh part: which, its tint, and where its vertices start in `Entry.vertices` — as many as its
    /// mesh has.
    mesh: struct { part: u16, tint: math.Color, first: u32 },
};

/// What a frame draws of a rig, in its order.
const Drawn = union(enum) {
    quad: SpritePass.Placed,
    triangle: SpritePass.Triangle,
};

const Entry = struct {
    group: Renderer2D.Group,
    visible: bool = true,
    placement: math.Mat4f,
    parts: std.ArrayList(Resolved) = .empty,
    /// The pose: each drawn part in the rig's frame, in draw order.
    posed: std.ArrayList(Posed) = .empty,
    /// The posed mesh parts' vertices, in the rig's frame, each part's a run of them.
    vertices: std.ArrayList(math.Vec2f) = .empty,
    /// `posed` placed by `placement`: what a frame draws, a region part a quad and a mesh part its
    /// triangles. Its capacity is the pose's, so placing again never allocates.
    placed: std.ArrayList(Drawn) = .empty,

    fn deinit(entry: *Entry, allocator: std.mem.Allocator) void {
        for (entry.parts.items) |part| switch (part) {
            .region => {},
            .mesh => |mesh| mesh.deinit(allocator),
        };
        entry.parts.deinit(allocator);
        entry.posed.deinit(allocator);
        entry.vertices.deinit(allocator);
        entry.placed.deinit(allocator);
    }
};

allocator: std.mem.Allocator,
entries: utils.SlotMap(.rig_parts, Entry),

pub fn init(allocator: std.mem.Allocator) PartSet {
    return .{ .allocator = allocator, .entries = .init(allocator) };
}

pub fn deinit(self: *PartSet) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| entry.value.deinit(self.allocator);
    self.entries.deinit();
}

/// What adding a rig or a part fails with: its atlas's load, a sprite its atlas lacks, a mesh part's
/// sprite trimmed or rotated in its atlas — each logged with the name — and out of memory.
pub const AddError = core.Assets.Error || error{ AtlasSpriteUnknown, RigMeshSpriteTrimmed };

/// A rig of `parts`, drawing none until posed, placed at `placement`, its atlases loaded into `assets`.
pub fn add(self: *PartSet, assets: *AssetSet, group: Renderer2D.Group, parts: []const Part, placement: math.Mat4f) AddError!Handle {
    var entry: Entry = .{ .group = group, .placement = placement };
    errdefer entry.deinit(self.allocator);
    try entry.parts.ensureTotalCapacity(self.allocator, parts.len);
    for (parts) |part| entry.parts.appendAssumeCapacity(try self.resolvePart(assets, part));
    return self.entries.create(entry);
}

/// `part` added to the rig, at the index it returns. Nothing for a removed rig, which answers 0.
pub fn addPart(self: *PartSet, handle: Handle, assets: *AssetSet, part: Part) AddError!u16 {
    const entry = self.entries.get(handle) orelse return 0;
    try entry.parts.ensureUnusedCapacity(self.allocator, 1);
    entry.parts.appendAssumeCapacity(try self.resolvePart(assets, part));
    return @intCast(entry.parts.items.len - 1);
}

fn resolvePart(self: *PartSet, assets: *AssetSet, part: Part) AddError!Resolved {
    const atlas = try assets.loadAtlas(part.atlas);
    const index = atlas.find(part.sprite) orelse {
        log.warn("atlas {f} has no sprite named '{s}'", .{ part.atlas, part.sprite });
        return error.AtlasSpriteUnknown;
    };
    const sprite = atlas.sprite(index) orelse unreachable; // `find` answers only with an index it has
    const mesh = part.mesh orelse {
        // At a pixel a unit: the pose's matrices are in the rig's pixels, scaled to the world by the rig.
        var quad = resolution.makeQuad(atlas.page, 1, sprite, .{ .position = .{ .x = 0, .y = 0, .z = 0 } });
        quad.filter = atlas.filter;
        quad.normal_map = atlas.normal_page;
        return .{ .region = .fromQuad(quad) };
    };
    // A mesh's uvs are on the untrimmed image, upright; a trimmed sprite's page rect holds less of it
    // and a rotated one holds it turned, so either would sample outside what the uvs mean.
    const whole: math.Rectf = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 1, .height = 1 } };
    if (sprite.rotated or !std.meta.eql(sprite.local, whole)) {
        log.warn("atlas {f}'s sprite '{s}' is {s}, which a rig's mesh part cannot be drawn from", .{ part.atlas, part.sprite, if (sprite.rotated) "rotated" else "trimmed" });
        return error.RigMeshSpriteTrimmed;
    }
    for (mesh.triangles) |triangle| for (triangle) |vertex| std.debug.assert(vertex < mesh.uvs.len);
    const texcoords = try self.allocator.alloc(math.Vec2f, mesh.uvs.len);
    errdefer self.allocator.free(texcoords);
    const width: f32 = @floatFromInt(sprite.size.width);
    const height: f32 = @floatFromInt(sprite.size.height);
    for (texcoords, mesh.uvs) |*texcoord, uv| texcoord.* = .{
        .x = sprite.uv.origin.x + uv[0] / width * sprite.uv.size.width,
        .y = sprite.uv.origin.y + uv[1] / height * sprite.uv.size.height,
    };
    return .{ .mesh = .{
        .page = atlas.page,
        .normal_map = atlas.normal_page,
        .filter = atlas.filter,
        .texcoords = texcoords,
        .triangles = try self.allocator.dupe([3]u16, mesh.triangles),
    } };
}

/// The rig drawing `poses`, in their order, from the next `render`. A pose naming no part of the rig, a
/// matrix for a mesh part, vertices for a region part or another count of them than its mesh has are
/// faults of the caller's. Nothing for a removed rig.
pub fn pose(self: *PartSet, handle: Handle, poses: []const PartPose) std.mem.Allocator.Error!void {
    const entry = self.entries.get(handle) orelse return;
    var vertex_count: usize = 0;
    var drawn_count: usize = 0;
    for (poses) |part_pose| switch (entry.parts.items[part_pose.part]) {
        .region => drawn_count += 1,
        .mesh => |mesh| {
            vertex_count += mesh.texcoords.len;
            drawn_count += mesh.triangles.len;
        },
    };
    try entry.posed.ensureTotalCapacity(self.allocator, poses.len);
    try entry.vertices.ensureTotalCapacity(self.allocator, vertex_count);
    try entry.placed.ensureTotalCapacity(self.allocator, drawn_count);
    entry.posed.clearRetainingCapacity();
    entry.vertices.clearRetainingCapacity();
    for (poses) |part_pose| switch (entry.parts.items[part_pose.part]) {
        .region => |region| {
            var placed = region.placeBy(.fromMat4(part_pose.shape.matrix));
            placed.data.tint = part_pose.tint;
            entry.posed.appendAssumeCapacity(.{ .quad = placed });
        },
        .mesh => |mesh| {
            const vertices = part_pose.shape.vertices;
            std.debug.assert(vertices.len == mesh.texcoords.len);
            entry.posed.appendAssumeCapacity(.{ .mesh = .{ .part = part_pose.part, .tint = part_pose.tint, .first = @intCast(entry.vertices.items.len) } });
            entry.vertices.appendSliceAssumeCapacity(vertices);
        },
    };
    place(entry);
}

fn place(entry: *Entry) void {
    const placement: SpritePass.Affine = .fromMat4(entry.placement);
    entry.placed.clearRetainingCapacity();
    for (entry.posed.items) |posed| switch (posed) {
        .quad => |quad| entry.placed.appendAssumeCapacity(.{ .quad = quad.placeBy(placement) }),
        .mesh => |drawn| {
            const mesh = entry.parts.items[drawn.part].mesh;
            const vertices = entry.vertices.items[drawn.first..][0..mesh.texcoords.len];
            for (mesh.triangles) |triangle| {
                var corners: [3]math.Vec2f = undefined;
                var texcoords: [3]math.Vec2f = undefined;
                for (triangle, &corners, &texcoords) |vertex, *corner, *texcoord| {
                    corner.* = placement.apply(vertices[vertex]);
                    texcoord.* = mesh.texcoords[vertex];
                }
                entry.placed.appendAssumeCapacity(.{ .triangle = .{
                    .corners = corners,
                    .depth = placement.depth(),
                    .texture = mesh.page,
                    .texcoords = texcoords,
                    .tint = drawn.tint,
                    .filter = mesh.filter,
                    .normal_map = mesh.normal_map,
                } });
            }
        },
    };
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *PartSet, handle: Handle) void {
    var entry = self.entries.take(handle) catch |err| return log.err("remove of rig {}/{}: {t}", .{ handle.index, handle.generation, err });
    entry.deinit(self.allocator);
}

/// Every rig of `group` removed.
pub fn removeGroup(self: *PartSet, group: Renderer2D.Group) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| if (entry.value.group.eql(group)) self.remove(entry.handle);
}

pub fn transform(self: *const PartSet, handle: Handle) ?math.Mat4f {
    return (self.entries.get(handle) orelse return null).placement;
}

/// The rig moved, turned or scaled to `placement`: its pose kept, the whole figure re-placed. Nothing
/// for a removed one.
pub fn setTransform(self: *PartSet, handle: Handle, placement: math.Mat4f) void {
    const entry = self.entries.get(handle) orelse return;
    entry.placement = placement;
    place(entry);
}

pub fn setVisible(self: *PartSet, handle: Handle, visible: bool) void {
    (self.entries.get(handle) orelse return).visible = visible;
}

/// The depth at which the rig covers `point` — any region part's rectangle or mesh part's triangle as
/// drawn — or `null` where none does, or it is hidden or removed.
pub fn findDepthAt(self: *const PartSet, handle: Handle, point: math.Vec2f) ?f32 {
    const entry = self.entries.get(handle) orelse return null;
    if (!entry.visible) return null;
    for (entry.placed.items) |drawn| switch (drawn) {
        .quad => |quad| if (quad.contains(point)) return quad.data.affine.depth(),
        .triangle => |triangle| if (triangle.contains(point)) return triangle.depth,
    };
    return null;
}

pub fn draw(self: *const PartSet, group: Renderer2D.Group, world: *SpritePass) std.mem.Allocator.Error!void {
    var it = self.entries.constIterator();
    while (it.next()) |entry| {
        const rig = entry.value;
        if (!rig.visible or !rig.group.eql(group)) continue;
        for (rig.placed.items) |drawn| switch (drawn) {
            .quad => |quad| try world.drawPlaced(quad),
            .triangle => |triangle| try world.drawPlacedTriangle(triangle),
        };
    }
}

test "a posed rig draws its parts in the pose's order, placed as a whole, its tint each part's" {
    var set = init(std.testing.allocator);
    defer set.deinit();
    // Two parts made by hand, unit quads, so no atlas is loaded.
    var entry: Entry = .{ .group = .{ .index = 0, .generation = 0 }, .placement = (math.Transform2D{ .position = .{ .x = 10, .y = 0, .z = 2 } }).mat4() };
    const unit: SpritePass.Placed = .fromQuad(.{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .texture = null, .source = null, .source_rotated = false, .tint = .white });
    try entry.parts.appendSlice(std.testing.allocator, &.{ .{ .region = unit }, .{ .region = unit } });
    const handle = try set.entries.create(entry);

    const moved = (math.Transform2D{ .position = .{ .x = 3, .y = 0, .z = 0 } }).mat4();
    try set.pose(handle, &.{ .{ .part = 1, .shape = .{ .matrix = moved }, .tint = .{ .r = 1, .g = 0, .b = 0, .a = 1 } }, .{ .part = 0, .shape = .{ .matrix = math.Matrix.identity(4, f32) } } });
    const placed = set.entries.get(handle).?.placed.items;
    try std.testing.expectEqual(@as(usize, 2), placed.len);
    // The first drawn is part 1, moved 3 in the rig's frame and 10 more by the placement.
    try std.testing.expectEqual(@as(f32, 13), placed[0].quad.data.affine.origin[0]);
    try std.testing.expectEqual(@as(f32, 0), placed[0].quad.data.tint.g);
    try std.testing.expectEqual(@as(f32, 10), placed[1].quad.data.affine.origin[0]);
    try std.testing.expectEqual(@as(f32, 2), set.findDepthAt(handle, .{ .x = 13, .y = 0 }).?);

    // Re-placed, the pose kept.
    set.setTransform(handle, (math.Transform2D{ .position = .{ .x = 20, .y = 0, .z = 2 } }).mat4());
    try std.testing.expectEqual(@as(f32, 23), set.entries.get(handle).?.placed.items[0].quad.data.affine.origin[0]);
    try std.testing.expectEqual(@as(?f32, null), set.findDepthAt(handle, .{ .x = 13, .y = 0 }));
    set.setVisible(handle, false);
    try std.testing.expectEqual(@as(?f32, null), set.findDepthAt(handle, .{ .x = 23, .y = 0 }));
}

/// Three sprites on a 64x64 page: `skin`, 32x16 at (16, 32), whole; `cut`, trimmed from 16x16; and
/// `turned`, stored rotated.
const test_layout: asset.AtlasLayout = .{
    .frames = &.{
        .{ .filename = "skin", .frame = .{ .x = 16, .y = 32, .w = 32, .h = 16 } },
        .{ .filename = "cut", .frame = .{ .x = 0, .y = 0, .w = 8, .h = 8 }, .trimmed = true, .spriteSourceSize = .{ .x = 4, .y = 4, .w = 8, .h = 8 }, .sourceSize = .{ .w = 16, .h = 16 } },
        .{ .filename = "turned", .frame = .{ .x = 0, .y = 16, .w = 8, .h = 4 }, .rotated = true },
    },
    .meta = .{ .image = "p.png", .size = .{ .w = 64, .h = 64 } },
};

/// An `Assets` holding one atlas, `test_layout` on a page no device made: the calls a set makes to load,
/// wait for, read and give back an atlas, and nothing else.
const OneAtlas = struct {
    var atlas: core.Assets.Atlas = undefined;
    fn loadAtlas(_: *anyopaque, _: asset.AtlasHandle) core.Assets.Error!void {}
    fn wait(_: *anyopaque, _: asset.Handle) core.Assets.Error!void {}
    fn get(_: *anyopaque, _: asset.AtlasHandle) ?core.Assets.Atlas {
        return atlas;
    }
    fn unload(_: *anyopaque, _: asset.Handle) void {}
    const vtab: core.Assets.VTab = vtab: {
        var table: core.Assets.VTab = undefined;
        table.loadAtlas = &loadAtlas;
        table.wait = &wait;
        table.atlas = &get;
        table.unload = &unload;
        break :vtab table;
    };
};

const test_atlas: asset.AtlasHandle = .fromInt(0x00000000_0000_4000_8000_000000000001);

/// A quad of the skin's image in two triangles, its corners counterclockwise from the top-left.
const skin_uvs = [_][2]f32{ .{ 0, 0 }, .{ 0, 16 }, .{ 32, 16 }, .{ 32, 0 } };
const skin_triangles = [_][3]u16{ .{ 0, 1, 2 }, .{ 2, 3, 0 } };

/// A sprite pass with no device behind it, which records and nothing else.
fn testPass() SpritePass {
    var pass: SpritePass = undefined;
    pass.allocator = std.testing.allocator;
    pass.draws = .empty;
    return pass;
}

test "a mesh part samples its sprite's rect in the page, and draws its triangles where the pose put its vertices, placed with the rig" {
    OneAtlas.atlas = .{ .page = .next(), .normal_page = .next(), .layout = &test_layout, .pixels_per_unit = 16, .filter = .nearest };
    var context: u8 = 0;
    var assets: AssetSet = .init(std.testing.allocator, .{ .ctx = &context, .vtab = &OneAtlas.vtab });
    defer assets.deinit();
    var set = init(std.testing.allocator);
    defer set.deinit();
    const group: Renderer2D.Group = .{ .index = 0, .generation = 0 };
    // A region part and a mesh part of one sprite.
    const handle = try set.add(&assets, group, &.{
        .{ .atlas = test_atlas, .sprite = "skin" },
        .{ .atlas = test_atlas, .sprite = "skin", .mesh = .{ .uvs = &skin_uvs, .triangles = &skin_triangles } },
    }, (math.Transform2D{ .position = .{ .x = 10, .y = 0, .z = 2 } }).mat4());

    // The vertices bent: the top-right corner moved up a unit, the rest where the rectangle is.
    const vertices = [_]math.Vec2f{ .{ .x = -1, .y = 0.5 }, .{ .x = -1, .y = -0.5 }, .{ .x = 1, .y = -0.5 }, .{ .x = 1, .y = 1.5 } };
    const red: math.Color = .{ .r = 1, .g = 0, .b = 0, .a = 1 };
    try set.pose(handle, &.{
        .{ .part = 1, .tint = red, .shape = .{ .vertices = &vertices } },
        // The rectangle, 32 by 16 pixels, at 16 pixels a unit: 2 by 1 about the rig's origin.
        .{ .part = 0, .shape = .{ .matrix = (math.Transform2D{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 1.0 / 16.0, .y = 1.0 / 16.0 } }).mat4() } },
    });

    var pass = testPass();
    defer pass.draws.deinit(std.testing.allocator);
    try set.draw(group, &pass);
    // In the pose's order: the mesh's two triangles, in its order, then the region's quad.
    try std.testing.expectEqual(@as(usize, 3), pass.draws.len);
    const shapes = pass.draws.items(.shape);
    try std.testing.expect(shapes[2] == .quad);
    const first = shapes[0].triangle;
    const second = shapes[1].triangle;
    // Placed by the rig, 10 along, at its depth.
    try std.testing.expectEqual(math.Vec2f{ .x = 9, .y = 0.5 }, first.corners[0]);
    try std.testing.expectEqual(math.Vec2f{ .x = 11, .y = -0.5 }, first.corners[2]);
    try std.testing.expectEqual(math.Vec2f{ .x = 11, .y = 1.5 }, second.corners[1]);
    try std.testing.expectEqual(@as(f32, 2), first.depth);
    try std.testing.expectEqual(red, first.tint);
    try std.testing.expectEqual(Gpu.Sampler.Filter.nearest, first.filter);
    // Pixel (0, 0) of the sprite is page pixel (16, 32), (32, 16) is (48, 48), over a 64-pixel page.
    try std.testing.expectEqual(math.Vec2f{ .x = 0.25, .y = 0.5 }, first.texcoords[0]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.75, .y = 0.75 }, first.texcoords[2]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.75, .y = 0.5 }, second.texcoords[1]);
    try std.testing.expectEqual(OneAtlas.atlas.page, pass.draws.items(.texture)[0].?);
    // Lit by its atlas's normal page, as a region part is: every triangle carries it.
    for (pass.draws.items(.normal_map)) |normal_map| try std.testing.expectEqual(OneAtlas.atlas.normal_page.?, normal_map.?);

    // Covered where the bent corner reaches, which the rectangle did not, and at its depth.
    try std.testing.expectEqual(@as(f32, 2), set.findDepthAt(handle, .{ .x = 10.9, .y = 1.2 }).?);
    try std.testing.expectEqual(@as(?f32, null), set.findDepthAt(handle, .{ .x = 9.1, .y = 1.2 }));

    // Moved without posing: the vertices go with it.
    set.setTransform(handle, (math.Transform2D{ .position = .{ .x = 20, .y = 0, .z = 3 } }).mat4());
    const moved = set.entries.get(handle).?.placed.items[0].triangle;
    try std.testing.expectEqual(math.Vec2f{ .x = 19, .y = 0.5 }, moved.corners[0]);
    try std.testing.expectEqual(@as(f32, 3), moved.depth);
}

test "a mesh part's vertices are copied, and a part added to the rig draws as a mesh too" {
    OneAtlas.atlas = .{ .page = .next(), .layout = &test_layout, .pixels_per_unit = 16, .filter = .linear };
    var context: u8 = 0;
    var assets: AssetSet = .init(std.testing.allocator, .{ .ctx = &context, .vtab = &OneAtlas.vtab });
    defer assets.deinit();
    var set = init(std.testing.allocator);
    defer set.deinit();
    const handle = try set.add(&assets, .{ .index = 0, .generation = 0 }, &.{}, math.Matrix.identity(4, f32));
    // The mesh handed over is a buffer the caller reuses: the part keeps its own.
    var uvs = skin_uvs;
    var triangles = skin_triangles;
    const part = try set.addPart(handle, &assets, .{ .atlas = test_atlas, .sprite = "skin", .mesh = .{ .uvs = &uvs, .triangles = &triangles } });
    uvs = @splat(.{ 0, 0 });
    triangles = @splat(.{ 0, 0, 0 });
    var vertices = [_]math.Vec2f{ .{ .x = 0, .y = 0 }, .{ .x = 0, .y = -1 }, .{ .x = 2, .y = -1 }, .{ .x = 2, .y = 0 } };
    try set.pose(handle, &.{.{ .part = part, .shape = .{ .vertices = &vertices } }});
    vertices = @splat(.{ .x = 0, .y = 0 });
    const drawn = set.entries.get(handle).?.placed.items;
    try std.testing.expectEqual(@as(usize, 2), drawn.len);
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = -1 }, drawn[0].triangle.corners[2]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.75, .y = 0.75 }, drawn[0].triangle.texcoords[2]);
}

test "a mesh part of a trimmed or a rotated sprite is refused by name, and the rig is not added" {
    OneAtlas.atlas = .{ .page = .next(), .layout = &test_layout, .pixels_per_unit = 16, .filter = .linear };
    var context: u8 = 0;
    var assets: AssetSet = .init(std.testing.allocator, .{ .ctx = &context, .vtab = &OneAtlas.vtab });
    defer assets.deinit();
    var set = init(std.testing.allocator);
    defer set.deinit();
    const mesh: Mesh = .{ .uvs = &skin_uvs, .triangles = &skin_triangles };
    const group: Renderer2D.Group = .{ .index = 0, .generation = 0 };
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    // A mesh part resolved before the refused one is freed with the rig that was not made.
    try std.testing.expectError(error.RigMeshSpriteTrimmed, set.add(&assets, group, &.{ .{ .atlas = test_atlas, .sprite = "skin", .mesh = mesh }, .{ .atlas = test_atlas, .sprite = "cut", .mesh = mesh } }, math.Matrix.identity(4, f32)));
    try std.testing.expectError(error.RigMeshSpriteTrimmed, set.add(&assets, group, &.{.{ .atlas = test_atlas, .sprite = "turned", .mesh = mesh }}, math.Matrix.identity(4, f32)));
    const handle = try set.add(&assets, group, &.{}, math.Matrix.identity(4, f32));
    try std.testing.expectError(error.RigMeshSpriteTrimmed, set.addPart(handle, &assets, .{ .atlas = test_atlas, .sprite = "cut", .mesh = mesh }));
    try std.testing.expectEqual(@as(usize, 0), set.entries.get(handle).?.parts.items.len);
    // As regions they draw, trimmed and rotated as their atlas says.
    _ = try set.addPart(handle, &assets, .{ .atlas = test_atlas, .sprite = "cut" });
    _ = try set.addPart(handle, &assets, .{ .atlas = test_atlas, .sprite = "turned" });
}

test "adding a rig with a mesh part fails whole on running out of memory, leaving nothing" {
    OneAtlas.atlas = .{ .page = .next(), .layout = &test_layout, .pixels_per_unit = 16, .filter = .linear };
    var context: u8 = 0;
    const mesh: Mesh = .{ .uvs = &skin_uvs, .triangles = &skin_triangles };
    var index: usize = 0;
    while (true) : (index += 1) {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = index });
        var assets: AssetSet = .init(std.testing.allocator, .{ .ctx = &context, .vtab = &OneAtlas.vtab });
        defer assets.deinit();
        var set = init(failing.allocator());
        defer set.deinit();
        _ = set.add(&assets, .{ .index = 0, .generation = 0 }, &.{ .{ .atlas = test_atlas, .sprite = "skin", .mesh = mesh }, .{ .atlas = test_atlas, .sprite = "skin", .mesh = mesh } }, math.Matrix.identity(4, f32)) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        if (!failing.has_induced_failure) break;
    }
}
