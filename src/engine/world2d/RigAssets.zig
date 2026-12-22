//! What a world's rigs run on: a skeleton per rig asset and a clip per clip asset, each made the first
//! time an entity needs it and kept for the world's life, and the parts the game added, kept with them.
//! Each owns a copy of its file (`rig2d.Skeleton`), so a reload replacing the asset leaves them whole.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const rig2d = @import("../rig2d/rigs.zig");
const AssetSet = @import("../assets/AssetSet.zig");

const RigAssets = @This();

const log = std.log.scoped(.engine);

/// A clip and the asset it was made from, which the events it plays name, and the rig it plays on.
const Loaded = struct {
    handle: asset.RigClipHandle,
    rig: asset.RigHandle,
    clip: rig2d.Clip,
};

allocator: std.mem.Allocator,
skeletons: std.AutoArrayHashMapUnmanaged(asset.RigHandle, *rig2d.Skeleton) = .empty,
clips: std.AutoArrayHashMapUnmanaged(asset.RigClipHandle, *Loaded) = .empty,
/// The names and points of the parts the game added, which the rigs borrow.
added: std.heap.ArenaAllocator,

pub fn init(allocator: std.mem.Allocator) RigAssets {
    return .{ .allocator = allocator, .added = .init(allocator) };
}

pub fn deinit(self: *RigAssets) void {
    for (self.skeletons.values()) |skeleton| {
        skeleton.deinit();
        self.allocator.destroy(skeleton);
    }
    self.skeletons.deinit(self.allocator);
    for (self.clips.values()) |loaded| {
        loaded.clip.deinit();
        self.allocator.destroy(loaded);
    }
    self.clips.deinit(self.allocator);
    self.added.deinit();
}

/// What `findSkeleton` fails with: its load, its meshes' atlases' loads, a mesh's sprite its atlas lacks,
/// and a skeleton its rig cannot make (`rig2d.Skeleton.InitError`) — each logged with the rig.
pub const FindSkeletonError = core.Assets.Error || rig2d.Skeleton.InitError || error{AtlasSpriteUnknown};

/// The skeleton of the rig `handle`, made from it through `assets` the first time, its meshes' atlases
/// loaded for their sprites' sizes.
pub fn findSkeleton(self: *RigAssets, assets: *AssetSet, handle: asset.RigHandle) FindSkeletonError!*const rig2d.Skeleton {
    if (self.skeletons.get(handle)) |skeleton| return skeleton;
    const file = try assets.loadRig(handle);
    // A mesh's vertices are placed by its sprite's size; a quad's is not read.
    const sizes = try self.allocator.alloc([2]f32, file.attachments.len);
    defer self.allocator.free(sizes);
    for (file.attachments, sizes) |attachment, *size| {
        size.* = .{ 0, 0 };
        if (attachment.mesh == null) continue;
        // The rig's own validation checked that a mesh is a sprite's, and its atlas a uuid.
        const atlas_handle = asset.AtlasHandle.parse(attachment.atlas.?) catch unreachable;
        const atlas = try assets.loadAtlas(atlas_handle);
        const index = atlas.find(attachment.sprite.?) orelse {
            log.warn("rig {f}: atlas {f} has no sprite named '{s}'", .{ handle, atlas_handle, attachment.sprite.? });
            return error.AtlasSpriteUnknown;
        };
        const sprite = atlas.sprite(index) orelse unreachable; // found above
        size.* = .{ @floatFromInt(sprite.size.width), @floatFromInt(sprite.size.height) };
    }
    try self.skeletons.ensureUnusedCapacity(self.allocator, 1);
    const skeleton = try self.allocator.create(rig2d.Skeleton);
    errdefer self.allocator.destroy(skeleton);
    var problem: rig2d.Skeleton.Problem = .{};
    skeleton.* = rig2d.Skeleton.init(self.allocator, file, sizes, &problem) catch |err| {
        switch (err) {
            error.OutOfMemory => {},
            error.RigMeshVertexOutOfBounds => log.warn("rig {f}: the mesh of '{s}' has vertex {d} outside its sprite", .{ handle, problem.attachment, problem.vertex.? }),
            error.RigMeshBoneDegenerate => log.warn("rig {f}: the mesh of '{s}' is weighted to the bone '{s}', scaled to nothing at rest", .{ handle, problem.attachment, problem.bone }),
        }
        return err;
    };
    self.skeletons.putAssumeCapacity(handle, skeleton);
    return skeleton;
}

/// What `findClip` fails with: its load and its rig's skeleton's (`FindSkeletonError`), a clip of another
/// rig — logged with both — and what it names that its rig lacks or deforms that is no mesh of as many
/// vertices (`rig2d.Clip.InitError`), logged with the name.
pub const FindClipError = FindSkeletonError || rig2d.Clip.InitError || error{RigClipOfAnotherRig};

/// The clip `handle` resolved against the skeleton of `rig`, made the first time. A clip whose file names
/// another rig is `error.RigClipOfAnotherRig`.
pub fn findClip(self: *RigAssets, assets: *AssetSet, rig: asset.RigHandle, handle: asset.RigClipHandle) FindClipError!*const rig2d.Clip {
    if (self.clips.get(handle)) |loaded| {
        // Resolved against its own rig's skeleton: on another's, its indices name other bones, slots and
        // parts.
        if (!loaded.rig.eql(rig)) {
            log.warn("rig clip {f} is a clip of the rig {f}, not of {f}", .{ handle, loaded.rig, rig });
            return error.RigClipOfAnotherRig;
        }
        return &loaded.clip;
    }
    const skeleton = try self.findSkeleton(assets, rig);
    const file = try assets.loadRigClip(handle);
    // The clip's own validation checked the uuid's text.
    const named = asset.RigHandle.parse(file.rig) catch unreachable;
    if (!named.eql(rig)) {
        log.warn("rig clip {f} is a clip of the rig {f}, not of {f}", .{ handle, named, rig });
        return error.RigClipOfAnotherRig;
    }
    try self.clips.ensureUnusedCapacity(self.allocator, 1);
    const loaded = try self.allocator.create(Loaded);
    errdefer self.allocator.destroy(loaded);
    loaded.* = .{ .handle = handle, .rig = rig, .clip = rig2d.Clip.init(self.allocator, skeleton, file) catch |err| {
        if (err != error.OutOfMemory) {
            const mismatch = file.checkAgainst(skeleton.rig).?;
            switch (mismatch.what) {
                .bone, .slot, .attachment, .draw_order, .constraint, .group => log.warn("rig clip {f} names the {t} '{s}', which its rig {f} lacks", .{ handle, mismatch.what, mismatch.name, rig }),
                .group_slot => log.warn("rig clip {f} keys the slot '{s}' under a group of its rig {f} that does not hold it", .{ handle, mismatch.name, rig }),
                .group_effect_missing => log.warn("rig clip {f} keys an effect of '{s}' that its rig {f} does not draw", .{ handle, mismatch.name, rig }),
                .constraint_key_mismatched => log.warn("rig clip {f} keys the constraint '{s}' of its rig {f} with a value of the other kind's", .{ handle, mismatch.name, rig }),
                .deform_not_mesh, .deform_miscounted => log.warn("rig clip {f} deforms the attachment '{s}' of its rig {f}, which is no mesh of as many vertices", .{ handle, mismatch.name, rig }),
            }
        }
        return err;
    } };
    self.clips.putAssumeCapacity(handle, loaded);
    return &loaded.clip;
}

/// The asset `clip` — one `findClip` made — was made from.
pub fn findClipHandle(clip: *const rig2d.Clip) asset.RigClipHandle {
    const loaded: *const Loaded = @alignCast(@fieldParentPtr("clip", clip));
    return loaded.handle;
}

/// `part` with its sprite's name or its shape's color, and its points, copied into memory kept for the
/// world's life, as a rig's own parts are in its skeleton.
pub fn keepPart(self: *RigAssets, part: rig2d.Skeleton.Attachment) std.mem.Allocator.Error!rig2d.Skeleton.Attachment {
    var kept = part;
    switch (kept.source) {
        .sprite => |*sprite| sprite.name = try self.added.allocator().dupe(u8, sprite.name),
        .shape => |*shape| shape.color = try self.added.allocator().dupe(u8, shape.color),
    }
    const points = try self.added.allocator().alloc(asset.Rig.Point, part.points.len);
    for (part.points, points) |point, *copied| copied.* = .{ .name = try self.added.allocator().dupe(u8, point.name), .x = point.x, .y = point.y, .rotation = point.rotation };
    kept.points = points;
    return kept;
}

test "a clip of another rig, or naming what its rig lacks, is refused by name; a clip found is made once" {
    // An `Assets` holding the test rig and three clips: the four calls a set makes to load, wait for,
    // read and give back a rig or a clip, and nothing else.
    const Files = struct {
        var arena: std.heap.ArenaAllocator = undefined;
        var rig: asset.Rig = undefined;
        var clips: [3]asset.RigClip = undefined;
        fn load(_: *anyopaque, _: anytype) core.Assets.Error!void {}
        fn loadRig(context: *anyopaque, handle: asset.RigHandle) core.Assets.Error!void {
            return load(context, handle);
        }
        fn loadRigClip(context: *anyopaque, handle: asset.RigClipHandle) core.Assets.Error!void {
            return load(context, handle);
        }
        fn wait(_: *anyopaque, _: asset.Handle) core.Assets.Error!void {}
        fn getRig(_: *anyopaque, _: asset.RigHandle) ?*const asset.Rig {
            return &rig;
        }
        fn getClip(_: *anyopaque, handle: asset.RigClipHandle) ?*const asset.RigClip {
            return &clips[@intCast(handle.value & 0xf)];
        }
        fn unload(_: *anyopaque, _: asset.Handle) void {}
        const vtab: core.Assets.VTab = vtab: {
            var table: core.Assets.VTab = undefined;
            table.loadRig = &loadRig;
            table.loadRigClip = &loadRigClip;
            table.wait = &wait;
            table.rig = &getRig;
            table.rigClip = &getClip;
            table.unload = &unload;
            break :vtab table;
        };
    };
    Files.arena = .init(std.testing.allocator);
    defer Files.arena.deinit();
    const arena = Files.arena.allocator();
    const rig_handle: asset.RigHandle = .fromInt(0x00000000_0000_4000_8000_0000000000a1);
    Files.rig = try asset.Rig.parse(arena, rig2d.Skeleton.testing.rig_json);
    const head = "{\"format\": \"egg9.rig_clip\", \"version\": 1, \"duration\": 1, ";
    Files.clips = .{
        try asset.RigClip.parse(arena, head ++ "\"rig\": \"00000000-0000-4000-8000-0000000000a1\", \"bones\": [{\"bone\": \"arm\"}]}"),
        try asset.RigClip.parse(arena, head ++ "\"rig\": \"00000000-0000-4000-8000-0000000000b2\"}"),
        try asset.RigClip.parse(arena, head ++ "\"rig\": \"00000000-0000-4000-8000-0000000000a1\", \"bones\": [{\"bone\": \"tail\"}]}"),
    };
    var context: u8 = 0;
    var set: AssetSet = .init(std.testing.allocator, .{ .ctx = &context, .vtab = &Files.vtab });
    defer set.deinit();
    var rigs = init(std.testing.allocator);
    defer rigs.deinit();

    const clip_handle: asset.RigClipHandle = .fromInt(0x00000000_0000_4000_8000_000000000c00);
    const clip = try rigs.findClip(&set, rig_handle, clip_handle);
    try std.testing.expectEqual(clip, try rigs.findClip(&set, rig_handle, clip_handle));
    try std.testing.expect(findClipHandle(clip).eql(clip_handle));
    try std.testing.expectEqual(try rigs.findSkeleton(&set, rig_handle), try rigs.findSkeleton(&set, rig_handle));

    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    try std.testing.expectError(error.RigClipOfAnotherRig, rigs.findClip(&set, rig_handle, .fromInt(0x00000000_0000_4000_8000_000000000c01)));
    // A clip found once for its rig is still refused for another: the cache answers for its own rig alone.
    try std.testing.expectError(error.RigClipOfAnotherRig, rigs.findClip(&set, .fromInt(0x00000000_0000_4000_8000_0000000000a9), clip_handle));
    try std.testing.expectError(error.RigClipNameMissing, rigs.findClip(&set, rig_handle, .fromInt(0x00000000_0000_4000_8000_000000000c02)));
}

test "a rig's meshes are placed by their sprites' sizes from their atlases; a sprite the atlas lacks or a vertex outside it is refused by name" {
    // An `Assets` holding three rigs of one mesh each and the atlas they name, whose one sprite, `flag`,
    // is 10 by 6: the calls a set makes to load, wait for, read and give back a rig or an atlas.
    const Files = struct {
        var arena: std.heap.ArenaAllocator = undefined;
        var rigs: [3]asset.Rig = undefined;
        var layout: asset.AtlasLayout = undefined;
        fn loadRig(_: *anyopaque, _: asset.RigHandle) core.Assets.Error!void {}
        fn loadAtlas(_: *anyopaque, _: asset.AtlasHandle) core.Assets.Error!void {}
        fn wait(_: *anyopaque, _: asset.Handle) core.Assets.Error!void {}
        fn getRig(_: *anyopaque, handle: asset.RigHandle) ?*const asset.Rig {
            return &rigs[@intCast(handle.value & 0xf)];
        }
        fn getAtlas(_: *anyopaque, _: asset.AtlasHandle) ?core.Assets.Atlas {
            return .{ .page = .{ .value = 0 }, .layout = &layout, .pixels_per_unit = 10, .filter = .linear };
        }
        fn unload(_: *anyopaque, _: asset.Handle) void {}
        const vtab: core.Assets.VTab = vtab: {
            var table: core.Assets.VTab = undefined;
            table.loadRig = &loadRig;
            table.loadAtlas = &loadAtlas;
            table.wait = &wait;
            table.rig = &getRig;
            table.atlas = &getAtlas;
            table.unload = &unload;
            break :vtab table;
        };
    };
    Files.arena = .init(std.testing.allocator);
    defer Files.arena.deinit();
    const arena = Files.arena.allocator();
    Files.layout = try asset.AtlasLayout.parse(arena,
        \\{"frames": [{"filename": "flag", "frame": {"x": 0, "y": 0, "w": 10, "h": 6}, "rotated": false, "trimmed": false,
        \\  "spriteSourceSize": {"x": 0, "y": 0, "w": 10, "h": 6}, "sourceSize": {"w": 10, "h": 6}}],
        \\ "meta": {"image": "flag.png", "size": {"w": 10, "h": 6}}}
    );
    const head = "{\"format\": \"egg9.rig\", \"version\": 2, \"bones\": [{\"name\": \"root\"}], \"attachments\": [{\"name\": \"flag\", \"atlas\": \"00000000-0000-4000-8000-000000000001\", ";
    Files.rigs = .{
        try asset.Rig.parse(arena, head ++ "\"sprite\": \"flag\", \"mesh\": {\"vertices\": [[0, 0], [10, 6], [5, 3]], \"triangles\": [[0, 1, 2]]}}]}"),
        try asset.Rig.parse(arena, head ++ "\"sprite\": \"banner\", \"mesh\": {\"vertices\": [[0, 0], [10, 6], [5, 3]], \"triangles\": [[0, 1, 2]]}}]}"),
        try asset.Rig.parse(arena, head ++ "\"sprite\": \"flag\", \"mesh\": {\"vertices\": [[0, 0], [11, 6], [5, 3]], \"triangles\": [[0, 1, 2]]}}]}"),
    };
    var context: u8 = 0;
    var set: AssetSet = .init(std.testing.allocator, .{ .ctx = &context, .vtab = &Files.vtab });
    defer set.deinit();
    var rigs = init(std.testing.allocator);
    defer rigs.deinit();

    // The flag's bottom-right corner, at (10, 6) on its sprite, is 5 right of its center and 3 down.
    const skeleton = try rigs.findSkeleton(&set, .fromInt(0x00000000_0000_4000_8000_0000000000a0));
    const corner = skeleton.attachments[0].mesh.?.vertices[1];
    try std.testing.expectEqual(@as(f32, 5), corner.x);
    try std.testing.expectEqual(@as(f32, -3), corner.y);

    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    try std.testing.expectError(error.AtlasSpriteUnknown, rigs.findSkeleton(&set, .fromInt(0x00000000_0000_4000_8000_0000000000a1)));
    try std.testing.expectError(error.RigMeshVertexOutOfBounds, rigs.findSkeleton(&set, .fromInt(0x00000000_0000_4000_8000_0000000000a2)));
}
