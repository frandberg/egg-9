//! The renderer's rigs: each a figure of parts — atlas sprites and shapes — drawn where its rig system
//! posed them and placed by its entity as a whole, in a group, reached by a handle (`Renderer2D.addRig`).
//! Each part is resolved once: a region part its quad in its own frame sized in pixels — a sprite's, or
//! a shape's solid quad cut to its outline — a mesh part its triangles and where each vertex samples its
//! page. A pose hands each drawn part a matrix in the rig's frame, or
//! a mesh part each vertex's place there, and the placement takes the whole figure into the world, so
//! moving the entity re-places it without posing it again. Its parts are drawn in the pose's order at
//! one depth, the first behind, a mesh's triangles in its order, and rigs in the order they were added.
//!
//! **A rig may draw parts as silhouettes** (`Silhouette`, `silhouette.zig`): the parts a pose names
//! members of one are drawn flat together into the renderer's silhouette images (`SilhouettePass`),
//! their effects laid over them, and composited back among the rig's other parts in the pose's order —
//! the outline where its first member is drawn, then each run of members next to each other in the
//! order where the run starts, keeping only that run's pixels.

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
const SilhouettePass = @import("../SilhouettePass.zig");
const silhouette = @import("silhouette.zig");
const screen = @import("../screen/screen.zig");

const PartSet = @This();

const log = std.log.scoped(.engine);

pub const Handle = utils.SlotHandle(.rig_parts);

pub const Silhouette = silhouette.Silhouette;

/// A part a rig can draw: a sprite of an atlas, by name — its rectangle, or a mesh of its image — or a
/// shape in one color.
pub const Part = union(enum) {
    sprite: SpritePart,
    /// A rounded box or an ellipse laid along the part's x axis from its head at the origin, in pixels
    /// as a sprite is, its color multiplied by a pose's tint; drawn as one solid quad cut to its outline,
    /// antialiased at any size, turn and stretch, and lit flat. One that is not whole is refused by
    /// `asset.Rig.Shape.validate`'s error.
    shape: asset.Rig.Shape,
};

/// A part drawn from a sprite of an atlas, by name.
pub const SpritePart = struct {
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
    /// The rig's silhouette it is drawn in, and as which member; `null` draws it as itself.
    silhouette: ?Silhouette.Membership = null,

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
    /// origin, trimmed and flipped as its atlas says, or a shape's quad around it, cut to it, its tint the
    /// shape's color.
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
    /// Per posed part, its silhouette and where its drawn shapes start in `placed`.
    posed_info: std.ArrayList(PosedInfo) = .empty,
    /// What it draws as silhouettes, each's members in `members`, and what the pose sets of each. Owned.
    silhouettes: []Silhouette = &.{},
    members: []Silhouette.Member = &.{},
    silhouette_poses: []Silhouette.Pose = &.{},
    /// Whether a silhouette the images had no room for, drawn as its parts, has been logged.
    fallback_logged: bool = false,

    fn deinit(entry: *Entry, allocator: std.mem.Allocator) void {
        allocator.free(entry.silhouettes);
        allocator.free(entry.members);
        allocator.free(entry.silhouette_poses);
        entry.posed_info.deinit(allocator);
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

const PosedInfo = struct {
    membership: ?Silhouette.Membership,
    first_placed: u32,
};

/// How a silhouette is drawn this frame.
const SilhouetteState = union(enum) {
    /// Into the images: its rectangle `rect` on the output at `origin` in them, the maps there and back.
    drawn: struct {
        rect: math.Recti,
        origin: [2]u32,
        /// Its first member's record among the frame's (`SilhouettePass.Placement`).
        first_member: u32,
        /// The world into the images' pixels, the depth taken to 0.
        to_images: SpritePass.Affine,
        /// The output's pixels into the world.
        to_world: SpritePass.Affine,
        outlined: bool = false,
    },
    /// None of it near the output: nothing drawn.
    hidden,
    /// As its parts, each by itself: where the images have no room for it, or no map to the output is.
    plain,
};

/// Where a frame is drawn: what a silhouette is sized and placed in the output's pixels by.
pub const View = struct {
    view_projection: math.Mat4f,
    size: math.Size2Du,
    /// Pixels a point: what a silhouette's lengths in points are.
    content_scale: f32,
};

allocator: std.mem.Allocator,
entries: utils.SlotMap(.rig_parts, Entry),
/// Scratch for drawing silhouettes, kept for its capacity.
owners: std.ArrayList(?u8) = .empty,
ranks: std.ArrayList(u8) = .empty,
runs: std.ArrayList(silhouette.Run) = .empty,
states: std.ArrayList(SilhouetteState) = .empty,
member_looks: std.ArrayList(SilhouettePass.MemberLook) = .empty,

pub fn init(allocator: std.mem.Allocator) PartSet {
    return .{ .allocator = allocator, .entries = .init(allocator) };
}

pub fn deinit(self: *PartSet) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| entry.value.deinit(self.allocator);
    self.entries.deinit();
    self.owners.deinit(self.allocator);
    self.ranks.deinit(self.allocator);
    self.runs.deinit(self.allocator);
    self.states.deinit(self.allocator);
    self.member_looks.deinit(self.allocator);
}

/// What adding a rig or a part fails with: its atlas's load, a sprite its atlas lacks, a mesh part's
/// sprite trimmed or rotated in its atlas — each logged with the name — a shape that is not whole
/// (`asset.Rig.ShapeError`, not logged: the caller handed it), and out of memory.
pub const AddError = core.Assets.Error || asset.Rig.ShapeError || error{ AtlasSpriteUnknown, RigMeshSpriteTrimmed };

/// A rig of `parts` and `silhouettes`, drawing none until posed, placed at `placement`, its atlases
/// loaded into `assets`. The silhouettes are copied; at most 256, each of at most 255 members.
pub fn add(self: *PartSet, assets: *AssetSet, group: Renderer2D.Group, parts: []const Part, silhouettes: []const Silhouette, placement: math.Mat4f) AddError!Handle {
    std.debug.assert(silhouettes.len <= 256);
    var entry: Entry = .{ .group = group, .placement = placement };
    errdefer entry.deinit(self.allocator);
    var member_count: usize = 0;
    for (silhouettes) |each| {
        std.debug.assert(each.members.len <= 255);
        member_count += each.members.len;
    }
    entry.members = try self.allocator.alloc(Silhouette.Member, member_count);
    entry.silhouettes = try self.allocator.alloc(Silhouette, silhouettes.len);
    entry.silhouette_poses = try self.allocator.alloc(Silhouette.Pose, silhouettes.len);
    @memset(entry.silhouette_poses, .{});
    var at: usize = 0;
    for (silhouettes, entry.silhouettes) |each, *copy| {
        @memcpy(entry.members[at..][0..each.members.len], each.members);
        copy.* = each;
        copy.members = entry.members[at..][0..each.members.len];
        at += each.members.len;
    }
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

fn resolvePart(self: *PartSet, assets: *AssetSet, given: Part) AddError!Resolved {
    const part = switch (given) {
        .sprite => |sprite| sprite,
        .shape => |shape| {
            try shape.validate();
            return .{ .region = .fromQuad(makeShapeQuad(shape)) };
        },
    };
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

/// `shape`, a whole one, as its quad in its part's frame, in pixels: around its span — from `overlaps[0]` before the head at
/// the origin to `overlaps[1]` past the tail — and as tall as its wider end, cut to its outline, its tint
/// its color.
fn makeShapeQuad(shape: asset.Rig.Shape) SpritePass.Quad {
    const span = shape.span();
    const height = @max(shape.widths[0], shape.widths[1]);
    const color = shape.readColor();
    const encoded: math.Color = .{
        .r = @as(f32, @floatFromInt(color[0])) / 255,
        .g = @as(f32, @floatFromInt(color[1])) / 255,
        .b = @as(f32, @floatFromInt(color[2])) / 255,
        .a = @as(f32, @floatFromInt(color[3])) / 255,
    };
    return .{
        .transform = .{ .position = .{ .x = span / 2 - shape.overlaps[0], .y = 0, .z = 0 }, .scale = .{ .x = span, .y = height } },
        .texture = null,
        .tint = .decodeSrgb(encoded),
        .coverage = switch (shape.kind) {
            .rounded => .{ .rounded = .{
                .aspect = span / height,
                .half_heights = .{ shape.widths[0] / height / 2, shape.widths[1] / height / 2 },
                .roundness = shape.roundness orelse 1,
            } },
            .ellipse => .{ .ellipse = .{ .taper = shape.widths[1] / shape.widths[0] } },
        },
    };
}

/// The rig drawing `poses`, in their order, from the next `render`, each of its silhouettes as
/// `silhouettes` says, one each. A pose naming no part of the rig, a matrix for a mesh part, vertices for
/// a region part or another count of them than its mesh has, a silhouette's member named by more than
/// one pose, and another count of silhouette poses than the rig's silhouettes, are faults of the
/// caller's. Nothing for a removed rig.
pub fn pose(self: *PartSet, handle: Handle, poses: []const PartPose, silhouettes: []const Silhouette.Pose) std.mem.Allocator.Error!void {
    const entry = self.entries.get(handle) orelse return;
    std.debug.assert(silhouettes.len == entry.silhouettes.len);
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
    try entry.posed_info.ensureTotalCapacity(self.allocator, poses.len);
    try entry.vertices.ensureTotalCapacity(self.allocator, vertex_count);
    try entry.placed.ensureTotalCapacity(self.allocator, drawn_count);
    entry.posed.clearRetainingCapacity();
    entry.posed_info.clearRetainingCapacity();
    entry.vertices.clearRetainingCapacity();
    // A member at most once a pose: so no silhouette has more drawn than members, and a rank fits a byte.
    var counts: [256]u16 = @splat(0);
    for (poses) |part_pose| {
        if (part_pose.silhouette) |membership| {
            std.debug.assert(membership.silhouette < entry.silhouettes.len);
            std.debug.assert(membership.member < entry.silhouettes[membership.silhouette].members.len);
            counts[membership.silhouette] += 1;
            std.debug.assert(counts[membership.silhouette] <= entry.silhouettes[membership.silhouette].members.len);
        }
        entry.posed_info.appendAssumeCapacity(.{ .membership = part_pose.silhouette, .first_placed = 0 });
    }
    @memcpy(entry.silhouette_poses, silhouettes);
    for (poses) |part_pose| switch (entry.parts.items[part_pose.part]) {
        .region => |region| {
            var placed = region.placeBy(.fromMat4(part_pose.shape.matrix));
            // A sprite's quad is white; a shape's its color, which the pose's tint multiplies.
            const own = region.data.tint;
            placed.data.tint = .{ .r = own.r * part_pose.tint.r, .g = own.g * part_pose.tint.g, .b = own.b * part_pose.tint.b, .a = own.a * part_pose.tint.a };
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
    for (entry.posed.items, entry.posed_info.items) |posed, *info| {
        info.first_placed = @intCast(entry.placed.items.len);
        placeOne(entry, posed, placement);
    }
}

fn placeOne(entry: *Entry, posed: Posed, placement: SpritePass.Affine) void {
    switch (posed) {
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
    }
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

/// `group`'s visible rigs handed to `world`, their silhouettes drawn into `silhouettes`' images and
/// composited among their parts, for a frame drawn through `view`.
pub fn draw(self: *PartSet, group: Renderer2D.Group, world: *SpritePass, silhouettes: *SilhouettePass, view: View) std.mem.Allocator.Error!void {
    var it = self.entries.iterator();
    while (it.next()) |entry| {
        const rig = entry.value;
        if (!rig.visible or !rig.group.eql(group)) continue;
        if (rig.silhouettes.len == 0) {
            try drawShapes(world, rig.placed.items);
            continue;
        }
        try self.drawWithSilhouettes(rig, world, silhouettes, view);
    }
}

fn drawShapes(world: *SpritePass, shapes: []const Drawn) !void {
    for (shapes) |drawn| switch (drawn) {
        .quad => |quad| try world.drawPlaced(quad),
        .triangle => |triangle| try world.drawPlacedTriangle(triangle),
    };
}

/// The shapes posed part `index` placed.
fn findShapes(rig: *const Entry, index: usize) []const Drawn {
    const end = if (index + 1 < rig.posed_info.items.len) rig.posed_info.items[index + 1].first_placed else rig.placed.items.len;
    return rig.placed.items[rig.posed_info.items[index].first_placed..end];
}

fn drawWithSilhouettes(self: *PartSet, rig: *Entry, world: *SpritePass, pass: *SilhouettePass, view: View) !void {
    const count = rig.posed_info.items.len;
    try self.owners.resize(self.allocator, count);
    try self.ranks.resize(self.allocator, count);
    for (rig.posed_info.items, self.owners.items) |info, *owner| owner.* = if (info.membership) |membership| membership.silhouette else null;
    try silhouette.findRuns(self.owners.items, self.ranks.items, &self.runs, self.allocator);

    const placement: SpritePass.Affine = .fromMat4(rig.placement);
    const depth = placement.depth();
    try self.states.resize(self.allocator, rig.silhouettes.len);
    const screen_map = screen.computeWorldToPixels(view.view_projection, view.size, depth);
    for (self.states.items, 0..) |*state, index| {
        state.* = if (screen_map) |map| try self.placeSilhouette(rig, @intCast(index), map, placement, pass, view) else .plain;
    }

    var next_run: usize = 0;
    for (0..count) |index| {
        const shapes = findShapes(rig, index);
        const owner = self.owners.items[index] orelse {
            try drawShapes(world, shapes);
            continue;
        };
        const state = &self.states.items[owner];
        switch (state.*) {
            .plain => try drawShapes(world, shapes),
            .hidden => {},
            .drawn => |*drawn| {
                // The outline once, where the silhouette's first member is drawn: whatever is drawn after
                // it covers it, and no run does.
                if (!drawn.outlined) {
                    drawn.outlined = true;
                    if (rig.silhouettes[owner].outline != null) try world.drawPlaced(makeComposite(drawn.*, depth, .{ .first = 0, .last = 0 }));
                }
                while (next_run < self.runs.items.len and self.runs.items[next_run].start < index) next_run += 1;
                if (next_run < self.runs.items.len and self.runs.items[next_run].start == index) {
                    const run = self.runs.items[next_run];
                    try world.drawPlaced(makeComposite(drawn.*, depth, .{ .first = run.first, .last = run.last }));
                }
                const clip: math.Recti = .{ .origin = .{ .x = @intCast(drawn.origin[0]), .y = @intCast(drawn.origin[1]) }, .size = drawn.rect.size };
                const rank = self.ranks.items[index];
                const member = drawn.first_member + rank - 1;
                for (shapes) |shape| switch (shape) {
                    .quad => |quad| {
                        var flat = quad.placeBy(drawn.to_images);
                        flat.clip = clip;
                        try pass.flat.drawRanked(flat, rank, member);
                    },
                    .triangle => |triangle| {
                        var flat = triangle;
                        for (&flat.corners) |*corner| corner.* = drawn.to_images.apply(corner.*);
                        flat.depth = 0;
                        flat.clip = clip;
                        try pass.flat.drawRankedTriangle(flat, rank, member);
                    },
                };
            },
        }
    }
}

/// Silhouette `index` of `rig` given a region of the images for this frame, its look and its members'
/// in the output's pixels, or the reason it is drawn otherwise.
fn placeSilhouette(self: *PartSet, rig: *Entry, index: u8, screen_map: SpritePass.Affine, placement: SpritePass.Affine, pass: *SilhouettePass, view: View) !SilhouetteState {
    const settings = rig.silhouettes[index];
    // Where its members are drawn on the output, in its pixels.
    var low: math.Vec2f = .{ .x = std.math.inf(f32), .y = std.math.inf(f32) };
    var high: math.Vec2f = .{ .x = -std.math.inf(f32), .y = -std.math.inf(f32) };
    for (self.owners.items, 0..) |owner, posed| {
        if (owner != index) continue;
        for (findShapes(rig, posed)) |shape| {
            var corners: [4]math.Vec2f = undefined;
            const used: []const math.Vec2f = switch (shape) {
                .quad => |quad| quad: {
                    const affine = quad.data.affine;
                    for (&corners, [4][2]f32{ .{ -0.5, -0.5 }, .{ 0.5, -0.5 }, .{ 0.5, 0.5 }, .{ -0.5, 0.5 } }) |*corner, at| corner.* = affine.apply(.{ .x = at[0], .y = at[1] });
                    break :quad &corners;
                },
                .triangle => |triangle| &triangle.corners,
            };
            for (used) |corner| {
                const pixel = screen_map.apply(corner);
                low = .{ .x = @min(low.x, pixel.x), .y = @min(low.y, pixel.y) };
                high = .{ .x = @max(high.x, pixel.x), .y = @max(high.y, pixel.y) };
            }
        }
    }
    if (!(low.x <= high.x and low.y <= high.y)) return .hidden;

    const figure_to_pixels = screen_map.compose(placement);
    const light_to_pixels = switch (settings.light_space) {
        .world => screen_map,
        .figure => figure_to_pixels,
    };
    var look: SilhouettePass.RegionLook = .{ .toward_light = silhouette.turnDirection(rig.silhouette_poses[index].toward_light, light_to_pixels) };
    if (settings.outline) |line| {
        look.outline_width = silhouette.measureEffectPixels(line.width, settings.unit, figure_to_pixels, view.content_scale);
        look.outline_color = line.color;
    }
    if (settings.inner_edge) |line| {
        look.edge_width = silhouette.measureEffectPixels(line.width, settings.unit, figure_to_pixels, view.content_scale);
        look.edge_color = line.color;
    }
    if (settings.shade) |shade| {
        look.shade_offset = silhouette.measureEffectPixels(shade.offset, settings.unit, figure_to_pixels, view.content_scale);
        look.shade_darkness = shade.darkness;
    }
    // How far any of its effects reads from a pixel: what the region must hold past the output's edge, so
    // a pixel on it reads what is there rather than taking the region's edge for the silhouette's.
    var reach = @max(look.outline_width, @max(look.edge_width, look.shade_offset));
    for (settings.members) |member| if (member.shadow) |shadow| {
        reach = @max(reach, silhouette.measureEffectPixels(shadow.offset, settings.unit, figure_to_pixels, view.content_scale));
    };
    // Room for the outline round it, and a pixel more, which nothing draws.
    const pad = @ceil(look.outline_width) + 1;
    const margin = @ceil(reach) + 1;
    const width: f32 = @floatFromInt(view.size.width);
    const height: f32 = @floatFromInt(view.size.height);
    // What is past the output by more than any effect reads draws nothing on it.
    const left = @max(@floor(low.x) - pad, -margin);
    const top = @max(@floor(low.y) - pad, -margin);
    const right = @min(@ceil(high.x) + pad, width + margin);
    const bottom = @min(@ceil(high.y) + pad, height + margin);
    if (!(right > left and bottom > top)) return .hidden;
    const to_world = screen_map.inverse() orelse return .plain;
    const rect: math.Recti = .{
        .origin = .{ .x = @intFromFloat(left), .y = @intFromFloat(top) },
        .size = .{ .width = @intFromFloat(right - left), .height = @intFromFloat(bottom - top) },
    };

    // The members' looks in the output's pixels, moved into the images with the region.
    self.member_looks.clearRetainingCapacity();
    for (rig.posed_info.items) |info| {
        const membership = info.membership orelse continue;
        if (membership.silhouette != index) continue;
        const member = settings.members[membership.member];
        var member_look: SilhouettePass.MemberLook = .{ .tone = membership.tone, .edge = membership.edge };
        if (member.tone_distance) |distance| member_look.tone_gradient = .{
            .from = figure_to_pixels.apply(membership.tone_from),
            .distance = silhouette.measurePixels(distance, settings.unit, figure_to_pixels, view.content_scale),
        };
        if (member.edge_fade) |fade| if (membership.edge_fade) {
            member_look.edge_fade = .{
                .from = figure_to_pixels.apply(membership.edge_from),
                .near = silhouette.measurePixels(fade.near, settings.unit, figure_to_pixels, view.content_scale),
                .far = silhouette.measurePixels(fade.far, settings.unit, figure_to_pixels, view.content_scale),
            };
        };
        if (member.shadow) |shadow| if (membership.shadow) {
            member_look.shadow_offset = silhouette.measureEffectPixels(shadow.offset, settings.unit, figure_to_pixels, view.content_scale);
            member_look.shadow_darkness = shadow.darkness;
        };
        try self.member_looks.append(self.allocator, member_look);
    }
    const region = try pass.addRegion(rect, look, self.member_looks.items) orelse {
        if (!rig.fallback_logged) {
            rig.fallback_logged = true;
            log.warn("a rig's silhouette of {}x{} pixels finds no room in the silhouette images; its parts are drawn without it", .{ rect.size.width, rect.size.height });
        }
        return .plain;
    };
    var to_images = screen_map;
    const origin = region.origin;
    to_images.origin = .{ screen_map.origin[0] + @as(f32, @floatFromInt(origin[0])) - left, screen_map.origin[1] + @as(f32, @floatFromInt(origin[1])) - top, -placement.depth() };
    return .{ .drawn = .{ .rect = rect, .origin = origin, .first_member = region.first_member, .to_images = to_images, .to_world = to_world } };
}

/// A silhouette's composite quad: its region of the images over its rectangle of the output, taken back
/// into the world at the rig's depth, keeping the ranks in `window`.
fn makeComposite(drawn: @FieldType(SilhouetteState, "drawn"), depth: f32, window: SpritePass.RankWindow) SpritePass.Placed {
    const w: f32 = @floatFromInt(drawn.rect.size.width);
    const h: f32 = @floatFromInt(drawn.rect.size.height);
    // The unit square onto the rectangle, its +y up the output — which counts down.
    const on_output: SpritePass.Affine = .{
        .axes = .{ w, 0, 0, -h },
        .origin = .{ @as(f32, @floatFromInt(drawn.rect.origin.x)) + w / 2, @as(f32, @floatFromInt(drawn.rect.origin.y)) + h / 2, 0 },
    };
    var affine = drawn.to_world.compose(on_output);
    affine.origin[2] = depth;
    return .{
        .texture = null,
        .data = .{
            .affine = affine,
            .source = .{ .origin = .{ .x = @floatFromInt(drawn.origin[0]), .y = @floatFromInt(drawn.origin[1]) }, .size = .{ .width = w, .height = h } },
            .source_rotated = false,
            .tint = .white,
            .filter = .nearest,
            .unlit = true,
            .silhouette = window,
        },
    };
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
    try set.pose(handle, &.{ .{ .part = 1, .shape = .{ .matrix = moved }, .tint = .{ .r = 1, .g = 0, .b = 0, .a = 1 } }, .{ .part = 0, .shape = .{ .matrix = math.Matrix.identity(4, f32) } } }, &.{});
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

/// A view of 64 x 64 pixels, a pixel a world unit about the origin, y up.
const test_view: View = .{
    .view_projection = .{ .{ 2.0 / 64.0, 0, 0, 0 }, .{ 0, -2.0 / 64.0, 0, 0 }, .{ 0, 0, 1, 0 }, .{ 0, 0, 0, 1 } },
    .size = .{ .width = 64, .height = 64 },
    .content_scale = 1,
};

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
        .{ .sprite = .{ .atlas = test_atlas, .sprite = "skin" } },
        .{ .sprite = .{ .atlas = test_atlas, .sprite = "skin", .mesh = .{ .uvs = &skin_uvs, .triangles = &skin_triangles } } },
    }, &.{}, (math.Transform2D{ .position = .{ .x = 10, .y = 0, .z = 2 } }).mat4());

    // The vertices bent: the top-right corner moved up a unit, the rest where the rectangle is.
    const vertices = [_]math.Vec2f{ .{ .x = -1, .y = 0.5 }, .{ .x = -1, .y = -0.5 }, .{ .x = 1, .y = -0.5 }, .{ .x = 1, .y = 1.5 } };
    const red: math.Color = .{ .r = 1, .g = 0, .b = 0, .a = 1 };
    try set.pose(handle, &.{
        .{ .part = 1, .tint = red, .shape = .{ .vertices = &vertices } },
        // The rectangle, 32 by 16 pixels, at 16 pixels a unit: 2 by 1 about the rig's origin.
        .{ .part = 0, .shape = .{ .matrix = (math.Transform2D{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 1.0 / 16.0, .y = 1.0 / 16.0 } }).mat4() } },
    }, &.{});

    var pass = testPass();
    defer pass.draws.deinit(std.testing.allocator);
    // A rig with no silhouette draws none: the silhouettes' pass is never touched.
    var silhouettes: SilhouettePass = undefined;
    try set.draw(group, &pass, &silhouettes, test_view);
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
    const handle = try set.add(&assets, .{ .index = 0, .generation = 0 }, &.{}, &.{}, math.Matrix.identity(4, f32));
    // The mesh handed over is a buffer the caller reuses: the part keeps its own.
    var uvs = skin_uvs;
    var triangles = skin_triangles;
    const part = try set.addPart(handle, &assets, .{ .sprite = .{ .atlas = test_atlas, .sprite = "skin", .mesh = .{ .uvs = &uvs, .triangles = &triangles } } });
    uvs = @splat(.{ 0, 0 });
    triangles = @splat(.{ 0, 0, 0 });
    var vertices = [_]math.Vec2f{ .{ .x = 0, .y = 0 }, .{ .x = 0, .y = -1 }, .{ .x = 2, .y = -1 }, .{ .x = 2, .y = 0 } };
    try set.pose(handle, &.{.{ .part = part, .shape = .{ .vertices = &vertices } }}, &.{});
    vertices = @splat(.{ .x = 0, .y = 0 });
    const drawn = set.entries.get(handle).?.placed.items;
    try std.testing.expectEqual(@as(usize, 2), drawn.len);
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = -1 }, drawn[0].triangle.corners[2]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.75, .y = 0.75 }, drawn[0].triangle.texcoords[2]);
}

test "a mesh member's triangles are drawn into its silhouette's region by its rank and its slot's record" {
    OneAtlas.atlas = .{ .page = .next(), .layout = &test_layout, .pixels_per_unit = 16, .filter = .linear };
    var context: u8 = 0;
    var assets: AssetSet = .init(std.testing.allocator, .{ .ctx = &context, .vtab = &OneAtlas.vtab });
    defer assets.deinit();
    var set = init(std.testing.allocator);
    defer set.deinit();
    const group: Renderer2D.Group = .{ .index = 0, .generation = 0 };
    const handle = try set.add(&assets, group, &.{
        .{ .sprite = .{ .atlas = test_atlas, .sprite = "skin" } },
        .{ .sprite = .{ .atlas = test_atlas, .sprite = "skin", .mesh = .{ .uvs = &skin_uvs, .triangles = &skin_triangles } } },
    }, &.{.{ .members = &.{ .{}, .{} } }}, math.Matrix.identity(4, f32));
    // The region first, member 0; the mesh after it, member 1.
    const vertices = [_]math.Vec2f{ .{ .x = -1, .y = 0.5 }, .{ .x = -1, .y = -0.5 }, .{ .x = 1, .y = -0.5 }, .{ .x = 1, .y = 0.5 } };
    try set.pose(handle, &.{
        .{ .part = 0, .shape = .{ .matrix = (math.Transform2D{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 1.0 / 16.0, .y = 1.0 / 16.0 } }).mat4() }, .silhouette = .{ .silhouette = 0, .member = 0 } },
        .{ .part = 1, .shape = .{ .vertices = &vertices }, .silhouette = .{ .silhouette = 0, .member = 1 } },
    }, &.{.{}});

    var world = testPass();
    defer world.draws.deinit(std.testing.allocator);
    var pass = testSilhouettePass();
    defer testSilhouettePassDeinit(&pass);
    try set.draw(group, &world, &pass, test_view);
    // Drawn flat: the region's quad, rank 1 and the region's first record; the mesh's two triangles,
    // rank 2 and its second.
    const flat = pass.flat.draws.items(.shape);
    try std.testing.expectEqual(@as(usize, 3), flat.len);
    try std.testing.expectEqual(@as(u8, 1), flat[0].quad.rank);
    try std.testing.expectEqual(@as(u32, 0), flat[0].quad.member);
    for (flat[1..]) |shape| {
        try std.testing.expectEqual(@as(u8, 2), shape.triangle.rank);
        try std.testing.expectEqual(@as(u32, 1), shape.triangle.member);
    }
}

test "a shape part is a quad of its color around its span, cut to it, its tint the pose's times its color, and one not whole refused by name" {
    var context: u8 = 0;
    var assets: AssetSet = .init(std.testing.allocator, .{ .ctx = &context, .vtab = &OneAtlas.vtab });
    defer assets.deinit();
    var set = init(std.testing.allocator);
    defer set.deinit();
    const group: Renderer2D.Group = .{ .index = 0, .generation = 0 };
    // 8 long from its head, reaching 1 before and past it — 10 from x −1 to 9, centered on 4 — and 4
    // wide at its head and 2 at its tail: a quad 10 by 4, its box 2.5 heights long, half 0.5 and 0.25
    // high at its ends. sRGB red is linear red.
    const limb: asset.Rig.Shape = .{ .length = 8, .widths = .{ 4, 2 }, .overlaps = .{ 1, 1 }, .color = "#ff0000" };
    const handle = try set.add(&assets, group, &.{.{ .shape = limb }}, &.{}, math.Matrix.identity(4, f32));
    try set.pose(handle, &.{.{ .part = 0, .shape = .{ .matrix = math.Matrix.identity(4, f32) }, .tint = .{ .r = 1, .g = 1, .b = 1, .a = 0.5 } }}, &.{});
    const quad = set.entries.get(handle).?.placed.items[0].quad;
    try std.testing.expectEqual(@as(?Gpu.Texture.Handle, null), quad.texture);
    try std.testing.expectEqual([3]f32{ 4, 0, 0 }, quad.data.affine.origin);
    try std.testing.expectEqual([4]f32{ 10, 0, 0, 4 }, quad.data.affine.axes);
    try std.testing.expectEqual(SpritePass.Quad.Rounded{ .aspect = 2.5, .half_heights = .{ 0.5, 0.25 } }, quad.data.coverage.rounded);
    try std.testing.expectEqual(math.Color{ .r = 1, .g = 0, .b = 0, .a = 0.5 }, quad.data.tint);
    // An ellipse tapers by its widths' ratio.
    const egg = try set.addPart(handle, &assets, .{ .shape = .{ .kind = .ellipse, .length = 8, .widths = .{ 4, 2 } } });
    try std.testing.expectEqual(@as(f32, 0.5), set.entries.get(handle).?.parts.items[egg].region.data.coverage.ellipse.taper);
    // A shape no file checked, handed in by a caller: refused, whether with the rig or added to it.
    const flat: asset.Rig.Shape = .{ .length = 8, .widths = .{ 0, 2 } };
    try std.testing.expectError(error.RigShapeWidthInvalid, set.add(&assets, group, &.{.{ .shape = flat }}, &.{}, math.Matrix.identity(4, f32)));
    try std.testing.expectError(error.RigShapeColorInvalid, set.addPart(handle, &assets, .{ .shape = .{ .length = 8, .widths = .{ 4, 2 }, .color = "red" } }));
    try std.testing.expectEqual(@as(usize, 2), set.entries.get(handle).?.parts.items.len);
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
    try std.testing.expectError(error.RigMeshSpriteTrimmed, set.add(&assets, group, &.{ .{ .sprite = .{ .atlas = test_atlas, .sprite = "skin", .mesh = mesh } }, .{ .sprite = .{ .atlas = test_atlas, .sprite = "cut", .mesh = mesh } } }, &.{}, math.Matrix.identity(4, f32)));
    try std.testing.expectError(error.RigMeshSpriteTrimmed, set.add(&assets, group, &.{.{ .sprite = .{ .atlas = test_atlas, .sprite = "turned", .mesh = mesh } }}, &.{}, math.Matrix.identity(4, f32)));
    const handle = try set.add(&assets, group, &.{}, &.{}, math.Matrix.identity(4, f32));
    try std.testing.expectError(error.RigMeshSpriteTrimmed, set.addPart(handle, &assets, .{ .sprite = .{ .atlas = test_atlas, .sprite = "cut", .mesh = mesh } }));
    try std.testing.expectEqual(@as(usize, 0), set.entries.get(handle).?.parts.items.len);
    // As regions they draw, trimmed and rotated as their atlas says.
    _ = try set.addPart(handle, &assets, .{ .sprite = .{ .atlas = test_atlas, .sprite = "cut" } });
    _ = try set.addPart(handle, &assets, .{ .sprite = .{ .atlas = test_atlas, .sprite = "turned" } });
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
        _ = set.add(&assets, .{ .index = 0, .generation = 0 }, &.{ .{ .sprite = .{ .atlas = test_atlas, .sprite = "skin", .mesh = mesh } }, .{ .sprite = .{ .atlas = test_atlas, .sprite = "skin", .mesh = mesh } } }, &.{}, math.Matrix.identity(4, f32)) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        if (!failing.has_induced_failure) break;
    }
}

/// A silhouettes' pass with no device behind it: regions packed and parts recorded, nothing drawn.
fn testSilhouettePass() SilhouettePass {
    var pass: SilhouettePass = undefined;
    pass.allocator = std.testing.allocator;
    pass.regions = .empty;
    pass.members = .empty;
    pass.packer = .{ .width = 256, .max_height = 256 };
    pass.flat = testPass();
    return pass;
}

fn testSilhouettePassDeinit(pass: *SilhouettePass) void {
    pass.regions.deinit(std.testing.allocator);
    pass.members.deinit(std.testing.allocator);
    pass.flat.draws.deinit(std.testing.allocator);
}

test "a silhouette's members are drawn into its region by rank, and composited where its outline and each run are drawn" {
    var set = init(std.testing.allocator);
    defer set.deinit();
    const unit: SpritePass.Placed = .fromQuad(.{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .texture = null, .source = null, .source_rotated = false, .tint = .white });
    const outlined: Silhouette = .{ .outline = .{ .width = 2 }, .members = &.{ .{}, .{} } };
    const handle = try set.add(undefined, .{ .index = 0, .generation = 0 }, &.{}, &.{outlined}, (math.Transform2D{ .position = .{ .x = 0, .y = 0, .z = 2 } }).mat4());
    try set.entries.get(handle).?.parts.appendSlice(std.testing.allocator, &.{ .{ .region = unit }, .{ .region = unit }, .{ .region = unit } });

    // Member 0 at x -4, a part in none at the origin, member 1 at x 4: each a square of four units.
    const square = struct {
        fn at(x: f32) math.Mat4f {
            return (math.Transform2D{ .position = .{ .x = x, .y = 0, .z = 0 }, .scale = .{ .x = 4, .y = 4 } }).mat4();
        }
    }.at;
    try set.pose(handle, &.{
        .{ .part = 0, .shape = .{ .matrix = square(-4) }, .silhouette = .{ .silhouette = 0, .member = 0 } },
        .{ .part = 1, .shape = .{ .matrix = square(0) } },
        .{ .part = 2, .shape = .{ .matrix = square(4) }, .silhouette = .{ .silhouette = 0, .member = 1, .tone = 0.5 } },
    }, &.{.{}});

    var world = testPass();
    defer world.draws.deinit(std.testing.allocator);
    var pass = testSilhouettePass();
    defer testSilhouettePassDeinit(&pass);
    try set.draw(.{ .index = 0, .generation = 0 }, &world, &pass, test_view);

    // On the 64-pixel output, x lands at x + 32 and y at 32 - y: the members cover columns 26 to 38 and
    // rows 30 to 34, and the outline's two pixels and one more pad them to a region of 18 x 10 from
    // (23, 27), first in the images.
    try std.testing.expectEqual(@as(usize, 1), pass.regions.items.len);
    try std.testing.expectEqual([4]i32{ 0, 0, 18, 10 }, pass.regions.items[0].rect);
    try std.testing.expectEqual(@as(f32, 2), pass.regions.items[0].outline_width);
    try std.testing.expectEqual(@as(usize, 2), pass.members.items.len);
    try std.testing.expectEqual(@as(f32, 0.5), pass.members.items[1].tone);

    // The world draws the outline where the first member is, its run, the part in none, then the second
    // member's run: what is drawn after a run covers it, and a later run covers what is before it.
    const shapes = world.draws.items(.shape);
    try std.testing.expectEqual(@as(usize, 4), shapes.len);
    const windows = [_]?SpritePass.RankWindow{ .{ .first = 0, .last = 0 }, .{ .first = 1, .last = 1 }, null, .{ .first = 2, .last = 2 } };
    for (windows, shapes) |window, shape| try std.testing.expectEqual(window, shape.quad.silhouette);
    // A composite covers its region of the output, taken back to the world at the rig's depth, and
    // samples its region of the images, unlit.
    const composite = shapes[0].quad;
    for ([_]f32{ 18, 0, 0, 10 }, composite.affine.axes) |expected, axis| try std.testing.expectApproxEqAbs(expected, axis, 1e-4);
    for ([_]f32{ 0, 0, 2 }, composite.affine.origin) |expected, at| try std.testing.expectApproxEqAbs(expected, at, 1e-4);
    try std.testing.expectEqual(math.Rectf{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 18, .height = 10 } }, composite.source.?);
    try std.testing.expect(composite.unlit);
    try std.testing.expectEqual(@as(?Gpu.Texture.Handle, null), world.draws.items(.texture)[0]);

    // The members drawn flat into the region, each by its rank, clipped to it: member 0's center (-4, 0)
    // is output pixel (28, 32), (5, 5) in the region, at depth 0.
    const flat = pass.flat.draws.items(.shape);
    try std.testing.expectEqual(@as(usize, 2), flat.len);
    try std.testing.expectEqual(@as(u8, 1), flat[0].quad.rank);
    try std.testing.expectEqual(@as(u8, 2), flat[1].quad.rank);
    // Each toned by its slot's record: the region's first, ranks 1 and 2 its records 0 and 1.
    try std.testing.expectEqual(@as(u32, 0), flat[0].quad.member);
    try std.testing.expectEqual(@as(u32, 1), flat[1].quad.member);
    for ([_]f32{ 5, 5, 0 }, flat[0].quad.affine.origin) |expected, at| try std.testing.expectApproxEqAbs(expected, at, 1e-4);
    for ([_]f32{ 4, 0, 0, -4 }, flat[0].quad.affine.axes) |expected, axis| try std.testing.expectApproxEqAbs(expected, axis, 1e-4);
    try std.testing.expectEqual(math.Recti{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 18, .height = 10 } }, pass.flat.draws.items(.clip)[0].?);

    // Without an outline, no outline composite; the runs alone.
    set.entries.get(handle).?.silhouettes[0].outline = null;
    world.draws.clearRetainingCapacity();
    pass.flat.draws.clearRetainingCapacity();
    pass.regions.clearRetainingCapacity();
    pass.members.clearRetainingCapacity();
    pass.packer = .{ .width = 256, .max_height = 256 };
    try set.draw(.{ .index = 0, .generation = 0 }, &world, &pass, test_view);
    try std.testing.expectEqual(@as(usize, 3), world.draws.len);
    try std.testing.expectEqual(@as(?SpritePass.RankWindow, .{ .first = 1, .last = 1 }), world.draws.items(.shape)[0].quad.silhouette);
}

test "a silhouette's light and its members' looks are its pose's: an edge, its fade and a shadow each switched off by it" {
    var set = init(std.testing.allocator);
    defer set.deinit();
    const unit: SpritePass.Placed = .fromQuad(.{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .texture = null, .source = null, .source_rotated = false, .tint = .white });
    const faded: Silhouette = .{ .members = &.{.{ .edge_fade = .{ .near = 1, .far = 2 }, .shadow = .{ .offset = 1, .darkness = 0.5 } }} };
    const handle = try set.add(undefined, .{ .index = 0, .generation = 0 }, &.{}, &.{faded}, math.Matrix.identity(4, f32));
    try set.entries.get(handle).?.parts.append(std.testing.allocator, .{ .region = unit });
    var world = testPass();
    defer world.draws.deinit(std.testing.allocator);
    var pass = testSilhouettePass();
    defer testSilhouettePassDeinit(&pass);

    // Lit from +x, toned a quarter, and every switch off: no edge, its fade or shadow in the record.
    try set.pose(handle, &.{.{ .part = 0, .shape = .{ .matrix = math.Matrix.identity(4, f32) }, .silhouette = .{ .silhouette = 0, .member = 0, .tone = 0.25, .edge = false, .edge_fade = false, .shadow = false } }}, &.{.{ .toward_light = .{ .x = 1, .y = 0 } }});
    try set.draw(.{ .index = 0, .generation = 0 }, &world, &pass, test_view);
    try std.testing.expectEqual([2]f32{ 1, 0 }, pass.regions.items[0].toward_light);
    const off = pass.members.items[0];
    try std.testing.expectEqual(@as(f32, 0.25), off.tone);
    try std.testing.expectEqual(@as(u32, 0), off.flags);
    try std.testing.expectEqual(@as(f32, 0), off.edge_far);
    try std.testing.expectEqual(@as(f32, 0), off.shadow_darkness);

    // Posed at the defaults, the member's own: its fade, a pixel a unit, and its shadow.
    world.draws.clearRetainingCapacity();
    pass.flat.draws.clearRetainingCapacity();
    pass.regions.clearRetainingCapacity();
    pass.members.clearRetainingCapacity();
    pass.packer = .{ .width = 256, .max_height = 256 };
    try set.pose(handle, &.{.{ .part = 0, .shape = .{ .matrix = math.Matrix.identity(4, f32) }, .silhouette = .{ .silhouette = 0, .member = 0 } }}, &.{.{}});
    try set.draw(.{ .index = 0, .generation = 0 }, &world, &pass, test_view);
    const on = pass.members.items[0];
    try std.testing.expect(on.flags != 0);
    try std.testing.expectEqual(@as(f32, 2), on.edge_far);
    try std.testing.expectEqual(@as(f32, 0.5), on.shadow_darkness);
}

test "a silhouette wholly off the output draws nothing, and one the images have no room for draws its parts" {
    var set = init(std.testing.allocator);
    defer set.deinit();
    const unit: SpritePass.Placed = .fromQuad(.{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .texture = null, .source = null, .source_rotated = false, .tint = .white });
    const handle = try set.add(undefined, .{ .index = 0, .generation = 0 }, &.{}, &.{.{ .members = &.{.{}} }}, math.Matrix.identity(4, f32));
    try set.entries.get(handle).?.parts.append(std.testing.allocator, .{ .region = unit });
    var world = testPass();
    defer world.draws.deinit(std.testing.allocator);
    var pass = testSilhouettePass();
    defer testSilhouettePassDeinit(&pass);

    // A hundred units right of a 64-unit view.
    try set.pose(handle, &.{.{ .part = 0, .shape = .{ .matrix = (math.Transform2D{ .position = .{ .x = 100, .y = 0, .z = 0 } }).mat4() }, .silhouette = .{ .silhouette = 0, .member = 0 } }}, &.{.{}});
    try set.draw(.{ .index = 0, .generation = 0 }, &world, &pass, test_view);
    try std.testing.expectEqual(@as(usize, 0), world.draws.len);
    try std.testing.expectEqual(@as(usize, 0), pass.regions.items.len);

    // On the output, with images too small for it: the part as itself, its fallback logged once.
    try set.pose(handle, &.{.{ .part = 0, .shape = .{ .matrix = math.Matrix.identity(4, f32) }, .silhouette = .{ .silhouette = 0, .member = 0 } }}, &.{.{}});
    pass.packer = .{ .width = 1, .max_height = 1 };
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    try set.draw(.{ .index = 0, .generation = 0 }, &world, &pass, test_view);
    try std.testing.expectEqual(@as(usize, 1), world.draws.len);
    try std.testing.expectEqual(@as(?SpritePass.RankWindow, null), world.draws.items(.shape)[0].quad.silhouette);
    try std.testing.expect(set.entries.get(handle).?.fallback_logged);
}
