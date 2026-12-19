//! The rigs that run: each a skeleton posed by the clip it plays — cross-faded from the last when asked —
//! with its bones overridden and its slots' parts swapped by the game, placed in the world as a whole,
//! reached by a handle. Its results are where each bone is (`boneTransform`, `findPoint`), what each slot
//! draws (`listDraws`) and the events playback passed (`update`), which whoever owns a renderer hands
//! on; the set names no renderer.
//!
//! **Stepped, never clocked**: `update` advances every rig by the step it is handed, so playback is the
//! same headless as on screen, run after run, and an event is reported in the step that passes it.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const Skeleton = @import("Skeleton.zig");
const Clip = @import("Clip.zig");
const Pose = @import("Pose.zig");

const RigSet = @This();

pub const Handle = utils.SlotHandle(.rig);

/// What a call naming a rig fails with: a handle whose rig was removed, or one this set never issued.
pub const HandleError = error{ HandleStale, HandleInvalid };

/// An event playback passed: its rig, the clip it is in, and its id among the clip's names.
pub const Event = struct {
    rig: Handle,
    clip: *const Clip,
    id: u16,
};

/// A part to draw: an attachment, its quad's matrix in the rig's frame — the unit square at the
/// sprite's place on its bone, in the rig's pixels, scaled to world units but not yet placed, so
/// whatever draws it places the rig as a whole — and its slot's color. In draw order, first behind.
pub const Draw = struct {
    /// An index into the skeleton's attachments, or past them into the ones the game added
    /// (`addAttachment`).
    attachment: u16,
    matrix: math.Mat4f,
    color: math.Color,
};

pub const PlayOptions = struct {
    /// Back to the start at the end, or held on the last pose.
    loop: bool = true,
    /// How fast: 1 at the clip's own pace.
    speed: f32 = 1,
    /// Where to start, in the clip's seconds.
    start: f32 = 0,
    /// The seconds the whole clip takes, in place of `speed`: a clip fitted to a phase of the game's.
    duration: ?f32 = null,
    /// Seconds over which the clip fades in over what played; 0 cuts to it.
    fade: f32 = 0,
};

/// What `play` refuses: a speed, a duration or a fade not finite or a duration not positive, a speed or
/// a fade below 0, and a start outside the clip.
pub const PlayError = HandleError || error{ PlaySpeedInvalid, PlayDurationInvalid, PlayFadeInvalid, PlayStartOutOfRange };

const Playing = struct {
    clip: *const Clip,
    time: f32,
    speed: f32,
    loop: bool,
    /// A clip played once that reached its end, holding its last pose.
    ended: bool = false,
};

const Instance = struct {
    skeleton: *const Skeleton,
    pose: Pose,
    /// Each bone's matrix in the rig's space, as the last `update` left it.
    worlds: []math.Mat4f,
    /// The game's own bone transforms, in place of what clips say.
    overrides: []?Skeleton.Local,
    /// What each slot shows under any clip: the rig's, until the game swaps it.
    base_attachments: []?u16,
    /// Parts the game added, after the skeleton's.
    extra: std.ArrayList(Skeleton.Attachment) = .empty,
    current: ?Playing = null,
    /// Fading out under `current` while `fade_elapsed` is short of `fade_duration`.
    previous: ?Playing = null,
    fade_elapsed: f32 = 0,
    fade_duration: f32 = 0,
    /// Where the rig is in the world.
    placement: math.Mat4f = math.Matrix.identity(4, f32),

    fn attachment(self: *const Instance, index: u16) *const Skeleton.Attachment {
        const own = self.skeleton.attachments;
        return if (index < own.len) &own[index] else &self.extra.items[index - own.len];
    }

    /// The rig's pixels into its frame's world units, before its placement.
    fn toFrame(self: *const Instance) math.Mat4f {
        const scale = self.skeleton.scale;
        return .{ .{ scale, 0, 0, 0 }, .{ 0, scale, 0, 0 }, .{ 0, 0, 1, 0 }, .{ 0, 0, 0, 1 } };
    }

    /// The rig's pixels into the world: scaled, then placed.
    fn toWorld(self: *const Instance) math.Mat4f {
        return math.Matrix.mulMat(self.placement, self.toFrame());
    }
};

allocator: std.mem.Allocator,
rigs: utils.SlotMap(.rig, Instance),
/// What the last `update` passed, handed out by it.
events: std.ArrayList(Event) = .empty,

pub fn init(allocator: std.mem.Allocator) RigSet {
    return .{ .allocator = allocator, .rigs = .init(allocator) };
}

pub fn deinit(self: *RigSet) void {
    var it = self.rigs.iterator();
    while (it.next()) |entry| self.free(entry.value);
    self.rigs.deinit();
    self.events.deinit(self.allocator);
}

fn free(self: *RigSet, instance: *Instance) void {
    instance.pose.deinit(self.allocator);
    self.allocator.free(instance.worlds);
    self.allocator.free(instance.overrides);
    self.allocator.free(instance.base_attachments);
    instance.extra.deinit(self.allocator);
}

/// A rig of `skeleton`, at its rest, placed at the origin. `skeleton` must stay where it is while the
/// rig runs.
pub fn add(self: *RigSet, skeleton: *const Skeleton) std.mem.Allocator.Error!Handle {
    var pose = try Pose.init(self.allocator, skeleton);
    errdefer pose.deinit(self.allocator);
    const worlds = try self.allocator.alloc(math.Mat4f, skeleton.bones.len);
    errdefer self.allocator.free(worlds);
    const overrides = try self.allocator.alloc(?Skeleton.Local, skeleton.bones.len);
    errdefer self.allocator.free(overrides);
    @memset(overrides, null);
    const base_attachments = try self.allocator.alloc(?u16, skeleton.slots.len);
    errdefer self.allocator.free(base_attachments);
    for (base_attachments, skeleton.slots) |*base, slot| base.* = slot.attachment;
    skeleton.computeWorlds(pose.locals, worlds);
    return self.rigs.create(.{ .skeleton = skeleton, .pose = pose, .worlds = worlds, .overrides = overrides, .base_attachments = base_attachments });
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *RigSet, handle: Handle) void {
    var instance = self.rigs.take(handle) catch |err| return std.log.scoped(.engine).err("remove of rig {}/{}: {t}", .{ handle.index, handle.generation, err });
    self.free(&instance);
}

/// Play `clip` on the rig as `options` say, from the next `update` — fading in over what plays, or
/// cutting to it. `clip` must have been resolved against the rig's skeleton and stay where it is while
/// it plays.
pub fn play(self: *RigSet, handle: Handle, clip: *const Clip, options: PlayOptions) PlayError!void {
    const instance = try self.rigs.validate(handle);
    std.debug.assert(clip.bones.len == 0 or clip.bones[clip.bones.len - 1].bone < instance.skeleton.bones.len);
    if (!std.math.isFinite(options.speed) or options.speed < 0) return error.PlaySpeedInvalid;
    if (!std.math.isFinite(options.fade) or options.fade < 0) return error.PlayFadeInvalid;
    if (!std.math.isFinite(options.start) or options.start < 0 or options.start > clip.duration) return error.PlayStartOutOfRange;
    const speed = if (options.duration) |seconds| speed: {
        if (!std.math.isFinite(seconds) or seconds <= 0) return error.PlayDurationInvalid;
        break :speed clip.duration / seconds;
    } else options.speed;
    instance.previous = if (options.fade > 0) instance.current else null;
    instance.fade_elapsed = 0;
    instance.fade_duration = options.fade;
    instance.current = .{ .clip = clip, .time = options.start, .speed = speed, .loop = options.loop };
}

/// Stop what the rig plays: from the next `update` it stands at rest, its overrides and swaps kept.
pub fn stop(self: *RigSet, handle: Handle) HandleError!void {
    const instance = try self.rigs.validate(handle);
    instance.current = null;
    instance.previous = null;
}

/// Where the rig's clip is, in its seconds, and whether a clip played once has ended; `null` with none.
pub fn playback(self: *const RigSet, handle: Handle) HandleError!?struct { time: f32, ended: bool } {
    const instance = try self.rigs.validate(handle);
    const current = instance.current orelse return null;
    return .{ .time = current.time, .ended = current.ended };
}

pub fn setPlacement(self: *RigSet, handle: Handle, placement: math.Mat4f) HandleError!void {
    (try self.rigs.validate(handle)).placement = placement;
}

/// The game's own transform for `bone`, relative to its parent and in the rig's units, in place of
/// whatever clips say — aiming, a cloak's spring — from the next `update` until set again or to `null`.
pub fn setOverride(self: *RigSet, handle: Handle, bone: u16, local: ?Skeleton.Local) HandleError!void {
    const instance = try self.rigs.validate(handle);
    instance.overrides[bone] = local;
}

/// What `slot` shows under any clip from the next `update` — a part of the skeleton's or one the game
/// added, or nothing. A clip keying the slot's attachment still shows its own while it says so.
pub fn setAttachment(self: *RigSet, handle: Handle, slot: u16, attachment: ?u16) HandleError!void {
    const instance = try self.rigs.validate(handle);
    if (attachment) |index| std.debug.assert(index < instance.skeleton.attachments.len + instance.extra.items.len);
    instance.base_attachments[slot] = attachment;
}

/// A part the game adds to this rig alone — a weapon its rig file does not name — at the index it
/// returns, which `setAttachment` takes. Its sprite name and points must stay where they are while the
/// rig runs.
pub fn addAttachment(self: *RigSet, handle: Handle, attachment: Skeleton.Attachment) (HandleError || std.mem.Allocator.Error)!u16 {
    const instance = try self.rigs.validate(handle);
    try instance.extra.append(self.allocator, attachment);
    return @intCast(instance.skeleton.attachments.len + instance.extra.items.len - 1);
}

/// Every rig advanced by `dt` seconds and posed: its clips, its fade, then the game's overrides. The
/// events playback passed, in rig order and time order within a rig, valid until the next `update`.
pub fn update(self: *RigSet, dt: f32) std.mem.Allocator.Error![]const Event {
    self.events.clearRetainingCapacity();
    var it = self.rigs.iterator();
    while (it.next()) |entry| {
        const instance = entry.value;
        if (instance.current) |*current| try self.advance(entry.handle, current, dt);
        if (instance.previous) |*previous| {
            // A clip fading out keeps its pace but reports nothing: its events are the one replacing it's.
            previous.time = advanceTime(previous.*, dt).time;
            instance.fade_elapsed += dt;
            if (instance.fade_elapsed >= instance.fade_duration) instance.previous = null;
        }
        posePlaying(instance);
    }
    return self.events.items;
}

/// `playing` moved on by `dt`, the events it passed collected.
fn advance(self: *RigSet, rig: Handle, playing: *Playing, dt: f32) std.mem.Allocator.Error!void {
    if (playing.ended) return;
    const from = playing.time;
    const moved = advanceTime(playing.*, dt);
    const Collect = struct {
        set: *RigSet,
        rig: Handle,
        clip: *const Clip,
        failed: *bool,
        fn add(collect: @This(), event: Clip.Event) void {
            collect.set.events.append(collect.set.allocator, .{ .rig = collect.rig, .clip = collect.clip, .id = event.id }) catch {
                collect.failed.* = true;
            };
        }
    };
    var failed = false;
    const collect: Collect = .{ .set = self, .rig = rig, .clip = playing.clip, .failed = &failed };
    const clip = playing.clip;
    if (moved.wraps == 0) {
        clip.findEvents(from, moved.time, moved.ended, collect, Collect.add);
    } else {
        clip.findEvents(from, clip.duration, false, collect, Collect.add);
        // A step longer than the clip passes all of it for each whole time round.
        for (1..moved.wraps) |_| clip.findEvents(0, clip.duration, false, collect, Collect.add);
        clip.findEvents(0, moved.time, false, collect, Collect.add);
    }
    if (failed) return error.OutOfMemory;
    playing.time = moved.time;
    playing.ended = moved.ended;
}

/// Where `playing` is after `dt`, how many times it wrapped round, and whether a clip played once ended.
fn advanceTime(playing: Playing, dt: f32) struct { time: f32, wraps: usize, ended: bool } {
    const duration = playing.clip.duration;
    const time = playing.time + dt * playing.speed;
    if (time < duration) return .{ .time = time, .wraps = 0, .ended = false };
    if (!playing.loop) return .{ .time = duration, .wraps = 0, .ended = true };
    const turns = @floor(time / duration);
    return .{ .time = time - turns * duration, .wraps = @intFromFloat(turns), .ended = false };
}

fn posePlaying(instance: *Instance) void {
    const pose = &instance.pose;
    pose.reset(instance.skeleton);
    @memcpy(pose.attachments, instance.base_attachments);
    if (instance.current) |current| {
        if (instance.previous) |previous| {
            pose.apply(instance.skeleton, previous.clip, previous.time, 1);
            pose.apply(instance.skeleton, current.clip, current.time, @min(instance.fade_elapsed / instance.fade_duration, 1));
        } else pose.apply(instance.skeleton, current.clip, current.time, 1);
    }
    for (pose.locals, instance.overrides) |*local, override| if (override) |own| {
        local.* = own;
    };
    instance.skeleton.computeWorlds(pose.locals, instance.worlds);
}

/// `bone`'s matrix in the world, as the last `update` posed it: its origin where the bone starts, its
/// x axis along it, in world units.
pub fn boneTransform(self: *const RigSet, handle: Handle, bone: u16) HandleError!math.Mat4f {
    const instance = try self.rigs.validate(handle);
    return math.Matrix.mulMat(instance.toWorld(), instance.worlds[bone]);
}

/// The point named `name` on the part `slot` shows, in the world — a blade's tip — or `null` when the
/// slot shows nothing or its part has no such point.
pub fn findPoint(self: *const RigSet, handle: Handle, slot: u16, name: []const u8) HandleError!?math.Mat4f {
    const instance = try self.rigs.validate(handle);
    const shown = instance.pose.attachments[slot] orelse return null;
    const part = instance.attachment(shown);
    const point = for (part.points) |point| {
        if (std.mem.eql(u8, point.name, name)) break point;
    } else return null;
    const on_bone = math.Matrix.mulMat(instance.worlds[instance.skeleton.slots[slot].bone], part.placement.mat4());
    const local = (Skeleton.Local{ .x = point.x, .y = point.y, .rotation = point.rotation }).mat4();
    return math.Matrix.mulMat(instance.toWorld(), math.Matrix.mulMat(on_bone, local));
}

/// What the rig draws, as the last `update` posed it, appended to `draws` in draw order: each slot
/// showing a part, in the rig's frame (`Draw`).
pub fn listDraws(self: *const RigSet, handle: Handle, allocator: std.mem.Allocator, draws: *std.ArrayList(Draw)) (HandleError || std.mem.Allocator.Error)!void {
    const instance = try self.rigs.validate(handle);
    const to_frame = instance.toFrame();
    try draws.ensureUnusedCapacity(allocator, instance.pose.order.len);
    for (instance.pose.order) |slot| {
        const shown = instance.pose.attachments[slot] orelse continue;
        const part = instance.attachment(shown);
        const on_bone = math.Matrix.mulMat(instance.worlds[instance.skeleton.slots[slot].bone], part.placement.mat4());
        draws.appendAssumeCapacity(.{ .attachment = shown, .matrix = math.Matrix.mulMat(to_frame, on_bone), .color = instance.pose.colors[slot] });
    }
}

/// A rig, a clip of it and a set to play it in, for the tests.
const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    skeleton: Skeleton,
    clip: Clip,
    set: RigSet,

    const clip_json =
        \\{"format": "egg9.rig_clip", "version": 1, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 1,
        \\ "bones": [{"bone": "arm", "rotate": [{"time": 0, "angle": 0}, {"time": 1, "angle": 90}]}],
        \\ "events": [{"time": 0, "name": "start"}, {"time": 0.5, "name": "hit"}]}
    ;

    fn init(fixture: *Fixture) !void {
        fixture.arena = .init(std.testing.allocator);
        errdefer fixture.arena.deinit();
        const rig = try fixture.arena.allocator().create(@import("asset").Rig);
        rig.* = try @import("asset").Rig.parse(fixture.arena.allocator(), Skeleton.testing.rig_json);
        fixture.skeleton = try Skeleton.init(std.testing.allocator, rig);
        const file = try fixture.arena.allocator().create(@import("asset").RigClip);
        file.* = try @import("asset").RigClip.parse(fixture.arena.allocator(), clip_json);
        fixture.clip = try Clip.init(std.testing.allocator, &fixture.skeleton, file);
        fixture.set = .init(std.testing.allocator);
    }

    fn deinit(fixture: *Fixture) void {
        fixture.set.deinit();
        fixture.clip.deinit(std.testing.allocator);
        fixture.skeleton.deinit(std.testing.allocator);
        fixture.arena.deinit();
    }
};

fn expectOrigin(expected: [2]f32, matrix: math.Mat4f) !void {
    try std.testing.expectApproxEqAbs(expected[0], matrix[3][0], 1e-4);
    try std.testing.expectApproxEqAbs(expected[1], matrix[3][1], 1e-4);
}

test "a rig plays its clip at the step's pace, placed and scaled into the world" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const set = &fixture.set;
    const rig = try set.add(&fixture.skeleton);
    // The rig at rest: the hand 15 pixels out, a tenth of a unit each.
    try expectOrigin(.{ 1.5, 0 }, try set.boneTransform(rig, 2));
    try set.setPlacement(rig, (math.Transform2D{ .position = .{ .x = 100, .y = 0, .z = 0 } }).mat4());
    try set.play(rig, &fixture.clip, .{});
    _ = try set.update(1.0 / 60.0 * 30);
    // Half way the arm has turned 45 degrees: the hand is 0.5 units along it from the arm's start.
    const half = std.math.sqrt1_2 * 0.5;
    try expectOrigin(.{ 101 + half, half }, try set.boneTransform(rig, 2));
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), (try set.playback(rig)).?.time, 1e-6);
}

test "events are reported once each in the step that passes them, round a loop and at a clip's end" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const set = &fixture.set;
    const rig = try set.add(&fixture.skeleton);
    try set.play(rig, &fixture.clip, .{});
    // The first step passes `start` at 0.
    var events = try set.update(0.25);
    try std.testing.expectEqual(@as(usize, 1), events.len);
    try std.testing.expectEqual(@as(u16, 0), events[0].id);
    events = try set.update(0.2);
    try std.testing.expectEqual(@as(usize, 0), events.len);
    // Past `hit` at 0.5 and round to `start` again.
    events = try set.update(0.6);
    try std.testing.expectEqual(@as(usize, 2), events.len);
    try std.testing.expectEqual(@as(u16, 1), events[0].id);
    try std.testing.expectEqual(@as(u16, 0), events[1].id);
    // A step of three whole clips passes each event three times.
    events = try set.update(3);
    try std.testing.expectEqual(@as(usize, 6), events.len);

    // Played once, it ends and holds, reporting nothing more.
    try set.play(rig, &fixture.clip, .{ .loop = false, .start = 0.9 });
    events = try set.update(0.5);
    try std.testing.expectEqual(@as(usize, 0), events.len);
    try std.testing.expect((try set.playback(rig)).?.ended);
    try std.testing.expectEqual(@as(f32, 1), (try set.playback(rig)).?.time);
}

test "a clip fitted to a duration plays the whole of it in that time, and a bad option is refused by name" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const set = &fixture.set;
    const rig = try set.add(&fixture.skeleton);
    try set.play(rig, &fixture.clip, .{ .duration = 0.25, .loop = false });
    _ = try set.update(0.125);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), (try set.playback(rig)).?.time, 1e-6);
    try std.testing.expectError(error.PlayDurationInvalid, set.play(rig, &fixture.clip, .{ .duration = 0 }));
    try std.testing.expectError(error.PlaySpeedInvalid, set.play(rig, &fixture.clip, .{ .speed = -1 }));
    try std.testing.expectError(error.PlayFadeInvalid, set.play(rig, &fixture.clip, .{ .fade = std.math.nan(f32) }));
    try std.testing.expectError(error.PlayStartOutOfRange, set.play(rig, &fixture.clip, .{ .start = 2 }));
    set.remove(rig);
    try std.testing.expectError(error.HandleStale, set.play(rig, &fixture.clip, .{}));
}

test "a fade mixes the new clip in over the old by how far through it is" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const set = &fixture.set;
    const rig = try set.add(&fixture.skeleton);
    // Held at the end, the arm turned 90.
    try set.play(rig, &fixture.clip, .{ .start = 1, .speed = 0, .loop = false });
    _ = try set.update(0);
    // Fading to the clip held at its start, turned 0, over a second: a quarter through, 67.5.
    try set.play(rig, &fixture.clip, .{ .start = 0, .speed = 0, .fade = 1 });
    _ = try set.update(0.25);
    try std.testing.expectApproxEqAbs(@as(f32, 67.5), fixture.set.rigs.get(rig).?.pose.locals[1].rotation, 1e-3);
    // Past the fade, the new clip alone.
    _ = try set.update(1);
    try std.testing.expectApproxEqAbs(@as(f32, 0), fixture.set.rigs.get(rig).?.pose.locals[1].rotation, 1e-3);
    try std.testing.expectEqual(@as(?Playing, null), fixture.set.rigs.get(rig).?.previous);
}

test "the game's override stands over the clip, and a swapped part is drawn with its points where it is" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const set = &fixture.set;
    const rig = try set.add(&fixture.skeleton);
    try set.play(rig, &fixture.clip, .{ .start = 1, .speed = 0, .loop = false });
    // The arm held straight by the game, whatever the clip says.
    try set.setOverride(rig, 1, .{ .x = 10 });
    _ = try set.update(0);
    try expectOrigin(.{ 1.5, 0 }, try set.boneTransform(rig, 2));

    // The sword's tip: the hand at 15, the sword 2 along it, its tip 4 more — 21 pixels.
    try expectOrigin(.{ 2.1, 0 }, (try set.findPoint(rig, 1, "tip")).?);
    try std.testing.expectEqual(@as(?math.Mat4f, null), try set.findPoint(rig, 1, "pommel"));
    try std.testing.expectEqual(@as(?math.Mat4f, null), try set.findPoint(rig, 0, "tip"));

    var draws: std.ArrayList(Draw) = .empty;
    defer draws.deinit(std.testing.allocator);
    try set.listDraws(rig, std.testing.allocator, &draws);
    try std.testing.expectEqual(@as(usize, 1), draws.items.len);
    try std.testing.expectEqual(@as(u16, 0), draws.items[0].attachment);
    try expectOrigin(.{ 1.7, 0 }, draws.items[0].matrix);

    // A part the game adds, swapped into the slot: drawn in its place, the rig's own unchanged.
    const added = try set.addAttachment(rig, .{ .placement = .{ .x = 3 }, .atlas = .fromInt(0x00000000_0000_4000_8000_000000000001), .sprite = "spear", .points = &.{} });
    try std.testing.expectEqual(@as(u16, 2), added);
    try set.setAttachment(rig, 1, added);
    _ = try set.update(0);
    draws.clearRetainingCapacity();
    try set.listDraws(rig, std.testing.allocator, &draws);
    try std.testing.expectEqual(added, draws.items[0].attachment);
    try expectOrigin(.{ 1.8, 0 }, draws.items[0].matrix);
    try set.setAttachment(rig, 1, null);
    _ = try set.update(0);
    draws.clearRetainingCapacity();
    try set.listDraws(rig, std.testing.allocator, &draws);
    try std.testing.expectEqual(@as(usize, 0), draws.items.len);
}
