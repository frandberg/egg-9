//! A rig of a `rig2d.RigSet` drawn by a `Renderer2D`: its skeleton's parts and groups handed to the
//! renderer as a figure (`add`), and each pose the set makes handed to that figure (`pose`). What a
//! `World2D` does for each of its rigs, for an app running a rig set itself — its own layout, a tool
//! showing a rig. Neither system names the other, so whatever owns both hands one's results to the
//! other, and this is that hand-off, written once.
//!
//! **Scratch kept for its capacity**: the draws, part poses and silhouette poses a pose is handed in,
//! reused each call, so posing every step allocates only when a rig is larger than any before.

const std = @import("std");
const math = @import("math");
const rig2d = @import("../rig2d/rigs.zig");
const AssetSet = @import("../assets/AssetSet.zig");
const Renderer2D = @import("../renderer2d/Renderer2D.zig");

const RigFigure = @This();

allocator: std.mem.Allocator,
draws: std.ArrayList(rig2d.RigSet.Draw) = .empty,
poses: std.ArrayList(Renderer2D.RigPartPose) = .empty,
silhouette_poses: std.ArrayList(Renderer2D.RigSilhouettePose) = .empty,

pub fn init(allocator: std.mem.Allocator) RigFigure {
    return .{ .allocator = allocator };
}

pub fn deinit(self: *RigFigure) void {
    self.draws.deinit(self.allocator);
    self.poses.deinit(self.allocator);
    self.silhouette_poses.deinit(self.allocator);
}

/// `skeleton`'s parts and groups as a figure of `renderer`'s, in `group`, at `placement`: each part's
/// sprite found through `assets`, each group a silhouette with its lengths in the rig's pixels made the
/// figure's world units. Removed as any drawable is (`Renderer2D.remove`).
pub fn add(self: *RigFigure, renderer: *Renderer2D, group: Renderer2D.Group, assets: *AssetSet, skeleton: *const rig2d.Skeleton, placement: math.Mat4f) Renderer2D.AddRigError!Renderer2D.RigHandle {
    const parts = try self.allocator.alloc(Renderer2D.RigPart, skeleton.attachments.len);
    defer self.allocator.free(parts);
    for (skeleton.attachments, parts) |attachment, *part| part.* = drawnPart(attachment);
    const silhouettes = try makeSilhouettes(self.allocator, skeleton);
    defer freeSilhouettes(self.allocator, silhouettes);
    return renderer.addRig(group, assets, parts, silhouettes, placement);
}

/// What the renderer draws of `attachment`, a part of a skeleton's or one added to a rig as it runs
/// (`rig2d.RigSet.addAttachment`), which `Renderer2D.addRigPart` takes.
pub fn drawnPart(attachment: rig2d.Skeleton.Attachment) Renderer2D.RigPart {
    return switch (attachment.source) {
        .sprite => |sprite| .{ .sprite = .{
            .atlas = sprite.atlas,
            .sprite = sprite.name,
            .mesh = if (attachment.mesh) |mesh| .{ .uvs = mesh.uvs, .triangles = mesh.triangles } else null,
        } },
        .shape => |shape| .{ .shape = shape },
    };
}

/// `drawn` handed the pose `rigs` last gave `played`, a rig of `skeleton`: each part it draws with its
/// matrix or its vertices and its tint — `tint` multiplying every one, white to leave them as posed —
/// each grouped part as its group's member, its fades measured from its bones where the pose put them,
/// and each group's light as posed. `played` must be live.
pub fn pose(self: *RigFigure, renderer: *Renderer2D, rigs: *const rig2d.RigSet, played: rig2d.RigSet.Handle, drawn: Renderer2D.RigHandle, skeleton: *const rig2d.Skeleton, tint: math.Color) std.mem.Allocator.Error!void {
    self.draws.clearRetainingCapacity();
    rigs.listDraws(played, self.allocator, &self.draws) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        error.HandleStale, error.HandleInvalid => unreachable,
    };
    self.poses.clearRetainingCapacity();
    try self.poses.ensureTotalCapacity(self.allocator, self.draws.items.len);
    for (self.draws.items) |draw| self.poses.appendAssumeCapacity(.{
        .part = draw.attachment,
        .tint = .{ .r = draw.color.r * tint.r, .g = draw.color.g * tint.g, .b = draw.color.b * tint.b, .a = draw.color.a * tint.a },
        .shape = switch (draw.shape) {
            .matrix => |matrix| .{ .matrix = matrix },
            .vertices => |vertices| .{ .vertices = vertices },
        },
        // A grouped slot's fades measured from its bones where this pose put them, and its look as posed.
        .silhouette = if (skeleton.slots[draw.slot].group) |group| .{
            .silhouette = group.group,
            .member = group.member,
            .tone = draw.look.tone,
            .edge = draw.look.edge,
            .edge_fade = draw.look.edge_fade,
            .shadow = draw.look.shadow,
            .tone_from = if (group.tone_bone) |bone| rigs.boneOrigin(played, bone) catch unreachable else .{ .x = 0, .y = 0 },
            .edge_from = if (group.edge_bone) |bone| rigs.boneOrigin(played, bone) catch unreachable else .{ .x = 0, .y = 0 },
        } else null,
    });
    // Each group's light as posed, a direction in its space.
    self.silhouette_poses.clearRetainingCapacity();
    try self.silhouette_poses.ensureTotalCapacity(self.allocator, skeleton.rig.groups.len);
    for (0..skeleton.rig.groups.len) |group| {
        const light = std.math.degreesToRadians(rigs.groupLight(played, @intCast(group)) catch unreachable);
        self.silhouette_poses.appendAssumeCapacity(.{ .toward_light = .{ .x = @cos(light), .y = @sin(light) } });
    }
    try renderer.poseRig(drawn, self.poses.items, self.silhouette_poses.items);
}

/// The silhouettes `skeleton`'s groups are drawn as, their lengths in the rig's pixels made the
/// figure's world units; what a pose sets of them each pose hands (`pose`). Freed by `freeSilhouettes`.
fn makeSilhouettes(allocator: std.mem.Allocator, skeleton: *const rig2d.Skeleton) std.mem.Allocator.Error![]Renderer2D.RigSilhouette {
    const Silhouette = Renderer2D.RigSilhouette;
    const groups = skeleton.rig.groups;
    const silhouettes = try allocator.alloc(Silhouette, groups.len);
    var made: usize = 0;
    errdefer {
        for (silhouettes[0..made]) |silhouette| allocator.free(silhouette.members);
        allocator.free(silhouettes);
    }
    for (groups, silhouettes) |group, *silhouette| {
        const scale: f32 = switch (group.unit) {
            .rig_pixels => skeleton.scale,
            .points => 1,
        };
        const members = try allocator.alloc(Silhouette.Member, group.slots.len);
        for (group.slots, members) |slot, *member| member.* = .{
            .tone_distance = if (slot.tone_gradient) |gradient| gradient.distance * scale else null,
            .edge_fade = if (slot.edge_fade) |fade| .{ .near = fade.near * scale, .far = fade.far * scale } else null,
            .shadow = if (slot.shadow) |shadow| .{ .offset = shadow.offset * scale, .darkness = shadow.darkness } else null,
        };
        silhouette.* = .{
            .unit = switch (group.unit) {
                .rig_pixels => .figure,
                .points => .points,
            },
            .light_space = switch (group.light_space) {
                .world => .world,
                .figure => .figure,
            },
            .outline = if (group.outline) |outline| .{ .width = outline.width * scale, .color = .{ .r = outline.color[0], .g = outline.color[1], .b = outline.color[2], .a = outline.color[3] } } else null,
            .shade = if (group.shade) |shade| .{ .offset = shade.offset * scale, .darkness = shade.darkness } else null,
            .inner_edge = if (group.inner_edge) |edge| .{ .width = edge.width * scale, .color = .{ .r = edge.color[0], .g = edge.color[1], .b = edge.color[2], .a = edge.color[3] } } else null,
            .members = members,
        };
        made += 1;
    }
    return silhouettes;
}

fn freeSilhouettes(allocator: std.mem.Allocator, silhouettes: []Renderer2D.RigSilhouette) void {
    for (silhouettes) |silhouette| allocator.free(silhouette.members);
    allocator.free(silhouettes);
}
