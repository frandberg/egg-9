//! The renderer's rigs: each a figure of parts — atlas sprites — drawn where its rig system posed them
//! and placed by its entity as a whole, in a group, reached by a handle (`Renderer2D.addRig`). Each part
//! is resolved once, its quad in its own frame sized in pixels; a pose hands each drawn part a matrix
//! in the rig's frame, and the placement takes the whole figure into the world, so moving the entity
//! re-places it without posing it again. Its parts are drawn in the pose's order at one depth, the
//! first behind, and rigs in the order they were added.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const utils = @import("utils");
const asset = @import("asset");

const Renderer2D = @import("../Renderer2D.zig");
const SpritePass = @import("../SpritePass.zig");
const AssetSet = @import("../../assets/AssetSet.zig");
const resolution = @import("../sprite/resolve.zig");

const PartSet = @This();

const log = std.log.scoped(.engine);

pub const Handle = utils.SlotHandle(.rig_parts);

/// A part a rig can draw: a sprite of an atlas, by name.
pub const Part = struct {
    atlas: asset.AtlasHandle,
    sprite: []const u8,
};

/// A part drawn: which, its quad's matrix in the rig's frame — the unit square at the part's place,
/// the sprite's size in pixels taking it to the sprite — and its tint.
pub const PartPose = struct {
    part: u16,
    matrix: math.Mat4f,
    tint: math.Color = .white,
};

const Entry = struct {
    group: Renderer2D.Group,
    visible: bool = true,
    placement: math.Mat4f,
    /// Each part's quad in its own frame, in pixels: its sprite's untrimmed size centered on the
    /// origin, trimmed and flipped as its atlas says.
    parts: std.ArrayList(SpritePass.Placed) = .empty,
    /// The pose: each drawn part's quad in the rig's frame.
    posed: std.ArrayList(SpritePass.Placed) = .empty,
    /// `posed` placed by `placement`: what a frame draws.
    placed: std.ArrayList(SpritePass.Placed) = .empty,

    fn deinit(entry: *Entry, allocator: std.mem.Allocator) void {
        entry.parts.deinit(allocator);
        entry.posed.deinit(allocator);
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

/// What adding a rig or a part fails with: its atlas's load, a sprite its atlas lacks — logged with the
/// name — and out of memory.
pub const AddError = core.Assets.Error || error{AtlasSpriteUnknown};

/// A rig of `parts`, drawing none until posed, placed at `placement`, its atlases loaded into `assets`.
pub fn add(self: *PartSet, assets: *AssetSet, group: Renderer2D.Group, parts: []const Part, placement: math.Mat4f) AddError!Handle {
    var entry: Entry = .{ .group = group, .placement = placement };
    errdefer entry.deinit(self.allocator);
    try entry.parts.ensureTotalCapacity(self.allocator, parts.len);
    for (parts) |part| entry.parts.appendAssumeCapacity(try resolvePart(assets, part));
    return self.entries.create(entry);
}

/// `part` added to the rig, at the index it returns. Nothing for a removed rig, which answers 0.
pub fn addPart(self: *PartSet, handle: Handle, assets: *AssetSet, part: Part) AddError!u16 {
    const entry = self.entries.get(handle) orelse return 0;
    try entry.parts.append(self.allocator, try resolvePart(assets, part));
    return @intCast(entry.parts.items.len - 1);
}

fn resolvePart(assets: *AssetSet, part: Part) AddError!SpritePass.Placed {
    const atlas = try assets.loadAtlas(part.atlas);
    const index = atlas.find(part.sprite) orelse {
        log.warn("atlas {f} has no sprite named '{s}'", .{ part.atlas, part.sprite });
        return error.AtlasSpriteUnknown;
    };
    // At a pixel a unit: the pose's matrices are in the rig's pixels, scaled to the world by the rig.
    var quad = resolution.makeQuad(atlas.page, 1, atlas.sprite(index) orelse unreachable, .{ .position = .{ .x = 0, .y = 0, .z = 0 } });
    quad.filter = atlas.filter;
    quad.normal_map = atlas.normal_page;
    return .fromQuad(quad);
}

/// The rig drawing `poses`, in their order, from the next `render`. A pose naming no part of the rig is
/// a fault of the caller's. Nothing for a removed rig.
pub fn pose(self: *PartSet, handle: Handle, poses: []const PartPose) std.mem.Allocator.Error!void {
    const entry = self.entries.get(handle) orelse return;
    try entry.posed.ensureTotalCapacity(self.allocator, poses.len);
    try entry.placed.ensureTotalCapacity(self.allocator, poses.len);
    entry.posed.clearRetainingCapacity();
    for (poses) |part_pose| {
        var placed = entry.parts.items[part_pose.part].placeBy(.fromMat4(part_pose.matrix));
        placed.data.tint = part_pose.tint;
        entry.posed.appendAssumeCapacity(placed);
    }
    place(entry);
}

fn place(entry: *Entry) void {
    const placement: SpritePass.Affine = .fromMat4(entry.placement);
    entry.placed.clearRetainingCapacity();
    for (entry.posed.items) |posed| entry.placed.appendAssumeCapacity(posed.placeBy(placement));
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

/// The depth at which the rig covers `point` — any part's rectangle as drawn — or `null` where none
/// does, or it is hidden or removed.
pub fn findDepthAt(self: *const PartSet, handle: Handle, point: math.Vec2f) ?f32 {
    const entry = self.entries.get(handle) orelse return null;
    if (!entry.visible) return null;
    for (entry.placed.items) |placed| if (placed.contains(point)) return placed.data.affine.depth();
    return null;
}

pub fn draw(self: *const PartSet, group: Renderer2D.Group, world: *SpritePass) std.mem.Allocator.Error!void {
    var it = self.entries.constIterator();
    while (it.next()) |entry| {
        const rig = entry.value;
        if (!rig.visible or !rig.group.eql(group)) continue;
        for (rig.placed.items) |placed| try world.drawPlaced(placed);
    }
}

test "a posed rig draws its parts in the pose's order, placed as a whole, its tint each part's" {
    var set = init(std.testing.allocator);
    defer set.deinit();
    // Two parts made by hand, unit quads, so no atlas is loaded.
    var entry: Entry = .{ .group = .{ .index = 0, .generation = 0 }, .placement = (math.Transform2D{ .position = .{ .x = 10, .y = 0, .z = 2 } }).mat4() };
    const unit: SpritePass.Placed = .fromQuad(.{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .texture = null, .source = null, .source_rotated = false, .tint = .white });
    try entry.parts.appendSlice(std.testing.allocator, &.{ unit, unit });
    const handle = try set.entries.create(entry);

    const moved = (math.Transform2D{ .position = .{ .x = 3, .y = 0, .z = 0 } }).mat4();
    try set.pose(handle, &.{ .{ .part = 1, .matrix = moved, .tint = .{ .r = 1, .g = 0, .b = 0, .a = 1 } }, .{ .part = 0, .matrix = math.Matrix.identity(4, f32) } });
    const placed = set.entries.get(handle).?.placed.items;
    try std.testing.expectEqual(@as(usize, 2), placed.len);
    // The first drawn is part 1, moved 3 in the rig's frame and 10 more by the placement.
    try std.testing.expectEqual(@as(f32, 13), placed[0].data.affine.origin[0]);
    try std.testing.expectEqual(@as(f32, 0), placed[0].data.tint.g);
    try std.testing.expectEqual(@as(f32, 10), placed[1].data.affine.origin[0]);
    try std.testing.expectEqual(@as(f32, 2), set.findDepthAt(handle, .{ .x = 13, .y = 0 }).?);

    // Re-placed, the pose kept.
    set.setTransform(handle, (math.Transform2D{ .position = .{ .x = 20, .y = 0, .z = 2 } }).mat4());
    try std.testing.expectEqual(@as(f32, 23), set.entries.get(handle).?.placed.items[0].data.affine.origin[0]);
    try std.testing.expectEqual(@as(?f32, null), set.findDepthAt(handle, .{ .x = 13, .y = 0 }));
    set.setVisible(handle, false);
    try std.testing.expectEqual(@as(?f32, null), set.findDepthAt(handle, .{ .x = 23, .y = 0 }));
}
