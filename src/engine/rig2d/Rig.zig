//! The rig component: an entity drawn as a jointed figure — the rig it is, and the clip it plays from
//! when it spawns, looped. Consumed by the rig system (`RigSet`), and drawn by the renderer from what
//! the system poses, placed by the entity's transform.

const std = @import("std");
const asset = @import("asset");

/// The skeleton and its parts.
rig: asset.RigHandle,
/// What it plays from its spawn, looped; none stands at rest until the game plays something.
clip: ?asset.RigClipHandle = null,

/// What drawing by this loads, appended to `handles`: its rig and its clip. The atlases its parts are
/// drawn from are known once the rig is read (`listRigAssets`).
pub fn listAssets(self: @This(), allocator: std.mem.Allocator, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    try handles.append(allocator, .{ .rig = self.rig });
    if (self.clip) |clip| try handles.append(allocator, .{ .rig_clip = clip });
}

/// The atlases `rig`'s parts are drawn from, each once, appended to `handles`.
pub fn listRigAssets(rig: *const asset.Rig, allocator: std.mem.Allocator, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    for (rig.attachments, 0..) |attachment, index| {
        // A shape part is drawn from no atlas.
        const text = attachment.atlas orelse continue;
        const atlas = asset.AtlasHandle.parse(text) catch unreachable; // the rig's own validation checked it
        for (rig.attachments[0..index]) |earlier| {
            if (std.mem.eql(u8, earlier.atlas orelse continue, text)) break;
        } else try handles.append(allocator, .{ .atlas = atlas });
    }
}

test "a rig lists itself and its clip, and once read, each atlas its parts are drawn from once, a shape part none" {
    const allocator = std.testing.allocator;
    var handles: std.ArrayList(asset.Handle) = .empty;
    defer handles.deinit(allocator);
    const rig_handle: asset.RigHandle = .fromInt(0x00000000_0000_4000_8000_0000000000a1);
    const clip: asset.RigClipHandle = .fromInt(0x00000000_0000_4000_8000_0000000000a2);
    try (@This(){ .rig = rig_handle, .clip = clip }).listAssets(allocator, &handles);
    try std.testing.expectEqual(@as(usize, 2), handles.items.len);
    try std.testing.expect(handles.items[1].rig_clip.eql(clip));

    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), @import("Skeleton.zig").testing.rig_json);
    handles.clearRetainingCapacity();
    try listRigAssets(&rig, allocator, &handles);
    // The sword and the axe share one atlas.
    try std.testing.expectEqual(@as(usize, 1), handles.items.len);
    try std.testing.expect(handles.items[0].atlas.eql(.fromInt(0x00000000_0000_4000_8000_000000000001)));
    // Its shape parts are drawn from no atlas: only the sword's is listed.
    const shapes = try asset.Rig.parse(arena.allocator(), @import("Skeleton.zig").testing.shape_rig_json);
    handles.clearRetainingCapacity();
    try listRigAssets(&shapes, allocator, &handles);
    try std.testing.expectEqual(@as(usize, 1), handles.items.len);
}
