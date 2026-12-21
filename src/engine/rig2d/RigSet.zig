//! The rigs that run: each a skeleton posed by the clip it plays — cross-faded from the last when asked —
//! with its bones overridden and its slots' parts swapped by the game, then its constraints applied,
//! placed in the world as a whole, reached by a handle. Its results are where each bone is
//! (`boneTransform`, `findPoint`), what each slot draws (`listDraws`) and the events playback passed
//! (`update`), which whoever owns a renderer hands on; the set names no renderer.
//!
//! **Stepped, never clocked**: `update` advances every rig by the step it is handed, so playback is the
//! same headless as on screen, run after run, and an event is reported in the step that passes it.
//!
//! **A pose is made in one order**: the rig's rest, its clips and their fade, the game's overrides, then
//! the rig's constraints in its order (`constraints.zig`), then the bones' matrices and the meshes'
//! vertices. Overrides come before constraints, so a constraint reads an overridden target — a foot planted on a
//! target bone the game moves — and moves the bones it moves even where the game overrides them.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const Skeleton = @import("Skeleton.zig");
const Clip = @import("Clip.zig");
const Pose = @import("Pose.zig");
const constraints = @import("constraints.zig");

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

/// A part to draw: an attachment, its slot's color, and where it is in the rig's frame — the rig's
/// pixels scaled to world units but not yet placed, so whatever draws it places the rig as a whole. In
/// draw order, first behind.
pub const Draw = struct {
    /// The slot showing it: what says which group it is drawn in (`Skeleton.Slot.group`).
    slot: u16,
    /// An index into the skeleton's attachments, or past them into the ones the game added
    /// (`addAttachment`).
    attachment: u16,
    color: math.Color,
    /// Its look in its group, as posed — the rig's, unless a clip keys it; the defaults for a slot in no
    /// group, unread.
    look: Pose.SlotLook,
    shape: Shape,

    pub const Shape = union(enum) {
        /// A quad: the unit square's matrix, taken to the sprite's place on its bone.
        matrix: math.Mat4f,
        /// A mesh: each vertex where its offsets and bones put it, as many as its mesh has, in its
        /// order. Owned by the set and valid until its next `update`.
        vertices: []const math.Vec2f,
    };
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
    /// The most vertices a mesh the game added has.
    extra_max_vertices: u32 = 0,
    /// Each bone's move from its rest, into the rig's frame (`Skeleton.computeSkinning`).
    skinning: []math.Mat4f,
    /// The vertices of every mesh a slot shows, as the last `update` placed them in the rig's frame,
    /// and where each slot's are among them — none for a slot showing a quad or nothing.
    vertices: std.ArrayList(math.Vec2f) = .empty,
    slot_vertices: []Range,
    /// The point in the world each ik constraint reaches for in place of its target bone, the game's
    /// (`setIkTarget`); `null` for a transform constraint, and for an ik constraint reaching for its bone.
    ik_targets: []?math.Vec2f,
    /// `ik_targets` in the rig's space, as the last pose took them.
    rig_targets: []?math.Vec2f,
    current: ?Playing = null,
    /// Fading out under `current` while `fade_elapsed` is short of `fade_duration`.
    previous: ?Playing = null,
    fade_elapsed: f32 = 0,
    fade_duration: f32 = 0,
    /// Where the rig is in the world.
    placement: math.Mat4f = math.Matrix.identity(4, f32),

    const Range = struct { start: u32 = 0, len: u32 = 0 };

    /// The most vertices the slots' meshes can hold at once: every slot showing the largest.
    fn countVertexCapacity(self: *const Instance) usize {
        return self.skeleton.slots.len * @max(self.skeleton.max_mesh_vertices, self.extra_max_vertices);
    }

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
/// What `advance` passed since the last `update`, which the next reports first.
advanced: std.ArrayList(Event) = .empty,

pub fn init(allocator: std.mem.Allocator) RigSet {
    return .{ .allocator = allocator, .rigs = .init(allocator) };
}

pub fn deinit(self: *RigSet) void {
    var it = self.rigs.iterator();
    while (it.next()) |entry| self.free(entry.value);
    self.rigs.deinit();
    self.events.deinit(self.allocator);
    self.advanced.deinit(self.allocator);
}

fn free(self: *RigSet, instance: *Instance) void {
    instance.pose.deinit(self.allocator);
    self.allocator.free(instance.worlds);
    self.allocator.free(instance.overrides);
    self.allocator.free(instance.base_attachments);
    instance.extra.deinit(self.allocator);
    self.allocator.free(instance.skinning);
    instance.vertices.deinit(self.allocator);
    self.allocator.free(instance.slot_vertices);
    self.allocator.free(instance.ik_targets);
    self.allocator.free(instance.rig_targets);
}

/// A rig of `skeleton`, at its rest with its constraints applied, placed at the origin. `skeleton` must
/// stay where it is while the rig runs.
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
    const skinning = try self.allocator.alloc(math.Mat4f, skeleton.bones.len);
    errdefer self.allocator.free(skinning);
    const slot_vertices = try self.allocator.alloc(Instance.Range, skeleton.slots.len);
    errdefer self.allocator.free(slot_vertices);
    const ik_targets = try self.allocator.alloc(?math.Vec2f, skeleton.constraints.len);
    errdefer self.allocator.free(ik_targets);
    @memset(ik_targets, null);
    const rig_targets = try self.allocator.alloc(?math.Vec2f, skeleton.constraints.len);
    errdefer self.allocator.free(rig_targets);
    var instance: Instance = .{ .skeleton = skeleton, .pose = pose, .worlds = worlds, .overrides = overrides, .base_attachments = base_attachments, .skinning = skinning, .slot_vertices = slot_vertices, .ik_targets = ik_targets, .rig_targets = rig_targets };
    try instance.vertices.ensureTotalCapacity(self.allocator, instance.countVertexCapacity());
    errdefer instance.vertices.deinit(self.allocator);
    posePlaying(&instance);
    return self.rigs.create(instance);
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *RigSet, handle: Handle) void {
    var instance = self.rigs.take(handle) catch |err| return std.log.scoped(.engine).err("remove of rig {}/{}: {t}", .{ handle.index, handle.generation, err });
    self.free(&instance);
    // What it passed by `advance` goes with it.
    var kept: usize = 0;
    for (self.advanced.items) |event| if (!std.meta.eql(event.rig, handle)) {
        self.advanced.items[kept] = event;
        kept += 1;
    };
    self.advanced.shrinkRetainingCapacity(kept);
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

/// What `setSpeed`, `setTime` and `advance` refuse beside `HandleError`: a rig playing no clip.
pub const PlaybackError = HandleError || error{PlaybackMissing};

/// The rig's clip played at `speed` from now on — 1 its own pace — where it is, with no restart and any
/// fade kept: during a fade, the clip fading in. A clip played fitted to a duration takes `speed` in place
/// of the speed that fitted it (`PlayOptions.duration`). A speed not finite or below 0 is refused as
/// `play`'s is (`error.PlaySpeedInvalid`).
pub fn setSpeed(self: *RigSet, handle: Handle, speed: f32) (PlaybackError || error{PlaySpeedInvalid})!void {
    const instance = try self.rigs.validate(handle);
    const current = &(instance.current orelse return error.PlaybackMissing);
    if (!std.math.isFinite(speed) or speed < 0) return error.PlaySpeedInvalid;
    current.speed = speed;
}

/// The rig's clip moved to `seconds` of it, seen from the next `update`, with no restart and any fade
/// kept: during a fade, the clip fading in. A looped clip wraps any finite time into its length; a clip
/// played once takes a time from 0 to its duration — its end holding its last pose — and refuses another
/// as `play` refuses a start outside it (`error.PlayStartOutOfRange`), as it does a time not finite. A
/// jump passes nothing: no event between the old time and the new is reported.
pub fn setTime(self: *RigSet, handle: Handle, seconds: f32) (PlaybackError || error{PlayStartOutOfRange})!void {
    const instance = try self.rigs.validate(handle);
    const current = &(instance.current orelse return error.PlaybackMissing);
    if (!std.math.isFinite(seconds)) return error.PlayStartOutOfRange;
    const duration = current.clip.duration;
    if (current.loop) {
        current.time = seconds - duration * @floor(seconds / duration);
        // A time a hair under a whole number of lengths rounds up to the length: back to the start.
        if (current.time >= duration) current.time = 0;
        current.ended = false;
    } else {
        if (seconds < 0 or seconds > duration) return error.PlayStartOutOfRange;
        current.time = seconds;
        current.ended = seconds == duration;
    }
}

/// The rig's clip moved on by `seconds` of its own time — not scaled by its speed, so a walk matched to
/// distance advances by the distance over its stride — seen from the next `update`, which reports the
/// events it passed, first and in order, exactly as a step's: round a loop as often as it wraps, and at
/// the end of a clip played once, which then holds. Any fade keeps its own time, driven by `update`
/// alone: during a fade, the clip fading in is moved and the one fading out is not. Seconds not finite or
/// below 0 are `error.PlayAdvanceInvalid`. Whole or not at all: out of memory moves nothing.
pub fn advance(self: *RigSet, handle: Handle, seconds: f32) (PlaybackError || std.mem.Allocator.Error || error{PlayAdvanceInvalid})!void {
    const instance = try self.rigs.validate(handle);
    const current = &(instance.current orelse return error.PlaybackMissing);
    if (!std.math.isFinite(seconds) or seconds < 0) return error.PlayAdvanceInvalid;
    var own_pace = current.*;
    own_pace.speed = 1;
    // Collected as a step's are, into the list the next step reports first.
    const pending = self.advanced.items.len;
    self.collectEvents(&self.advanced, handle, own_pace, seconds) catch |err| {
        self.advanced.shrinkRetainingCapacity(pending);
        return err;
    };
    if (current.ended) return;
    const moved = advanceTime(own_pace, seconds);
    current.time = moved.time;
    current.ended = moved.ended;
}

/// Where the rig's clip is, in its seconds, and whether a clip played once has ended; `null` with none.
pub fn playback(self: *const RigSet, handle: Handle) HandleError!?struct { time: f32, ended: bool } {
    const instance = try self.rigs.validate(handle);
    const current = instance.current orelse return null;
    return .{ .time = current.time, .ended = current.ended };
}

/// The rig placed in the world at `placement`. A rig reaching for an ik target the game set in the world
/// is posed again at once, so the target stays where the game put it however the rig is moved after its
/// step — the answer is whether it was, and its draws then changed. One whose room for its meshes has not
/// been made since a mesh part was added waits for its next `update`.
pub fn setPlacement(self: *RigSet, handle: Handle, placement: math.Mat4f) HandleError!bool {
    const instance = try self.rigs.validate(handle);
    const moved = !std.meta.eql(instance.placement, placement);
    instance.placement = placement;
    if (!moved) return false;
    for (instance.ik_targets) |target| {
        if (target != null) break;
    } else return false;
    if (instance.vertices.capacity < instance.countVertexCapacity()) return false;
    posePlaying(instance);
    return true;
}

/// The game's own transform for `bone`, relative to its parent and in the rig's units, in place of
/// whatever clips say — aiming, a cloak's spring — from the next `update` until set again or to `null`.
pub fn setOverride(self: *RigSet, handle: Handle, bone: u16, local: ?Skeleton.Local) HandleError!void {
    const instance = try self.rigs.validate(handle);
    instance.overrides[bone] = local;
}

/// A point in the world the ik constraint at `constraint` — an index into the skeleton's constraints,
/// which must be an ik constraint's — reaches for from the next `update`, in place of its rig's target
/// bone, until set again, or to `null` for the bone again. Taken into the rig's space through its
/// placement and scale as each update poses it, so it stays where it is in the world as the rig moves; a
/// placement scaled to nothing takes none, and the rig's target bone stands. A point on another rig — a
/// bone of it (`boneTransform`), a point of its part (`findPoint`) — handed here each step is how a
/// chain reaches for one.
pub fn setIkTarget(self: *RigSet, handle: Handle, constraint: u16, target: ?math.Vec2f) HandleError!void {
    const instance = try self.rigs.validate(handle);
    std.debug.assert(instance.skeleton.constraints[constraint].kind == .ik);
    instance.ik_targets[constraint] = target;
}

/// What `slot` shows under any clip from the next `update` — a part of the skeleton's or one the game
/// added, or nothing. A clip keying the slot's attachment still shows its own while it says so.
pub fn setAttachment(self: *RigSet, handle: Handle, slot: u16, attachment: ?u16) HandleError!void {
    const instance = try self.rigs.validate(handle);
    if (attachment) |index| std.debug.assert(index < instance.skeleton.attachments.len + instance.extra.items.len);
    instance.base_attachments[slot] = attachment;
}

/// A part the game adds to this rig alone — a weapon its rig file does not name — at the index it
/// returns, which `setAttachment` takes. Its sprite name, points and mesh must stay where they are
/// while the rig runs. A mesh is placed by the bone of the slot showing it unless it has a skin, whose
/// bones are the skeleton's; no clip deforms it.
/// How many parts the rig has: its skeleton's and those the game added (`addAttachment`).
pub fn countAttachments(self: *const RigSet, handle: Handle) HandleError!usize {
    const instance = try self.rigs.validate(handle);
    return instance.skeleton.attachments.len + instance.extra.items.len;
}

/// Room for one more part on the rig, so the `addAttachment` after it cannot run out of memory: for a
/// caller that keeps the part somewhere else too, and must not have one side hold it without the other.
pub fn reserveAttachment(self: *RigSet, handle: Handle) (HandleError || std.mem.Allocator.Error)!void {
    const instance = try self.rigs.validate(handle);
    try instance.extra.ensureUnusedCapacity(self.allocator, 1);
}

pub fn addAttachment(self: *RigSet, handle: Handle, attachment: Skeleton.Attachment) (HandleError || std.mem.Allocator.Error)!u16 {
    const instance = try self.rigs.validate(handle);
    try instance.extra.append(self.allocator, attachment);
    if (attachment.mesh) |mesh| instance.extra_max_vertices = @max(instance.extra_max_vertices, @as(u32, @intCast(mesh.vertices.len)));
    return @intCast(instance.skeleton.attachments.len + instance.extra.items.len - 1);
}

/// Every rig advanced by `dt` seconds and posed: its clips, its fade, the game's overrides, then its
/// constraints, and its meshes' vertices placed. The events playback passed, in rig order and time order
/// within a rig, valid until the next `update`. Whole or not at all: out of memory leaves every rig as it
/// was and reports no event, so a later step passes them again.
pub fn update(self: *RigSet, dt: f32) std.mem.Allocator.Error![]const Event {
    self.events.clearRetainingCapacity();
    // What `advance` passed since the last step, first; kept for the next if this one fails.
    try self.events.appendSlice(self.allocator, self.advanced.items);
    // Everything that allocates first — room for each rig's meshes, then the events the step passes —
    // and only then anything moved.
    var it = self.rigs.iterator();
    while (it.next()) |entry| try entry.value.vertices.ensureTotalCapacity(self.allocator, entry.value.countVertexCapacity());
    it = self.rigs.iterator();
    while (it.next()) |entry| {
        if (entry.value.current) |current| self.collectEvents(&self.events, entry.handle, current, dt) catch |err| {
            self.events.clearRetainingCapacity();
            return err;
        };
    }
    it = self.rigs.iterator();
    while (it.next()) |entry| {
        const instance = entry.value;
        if (instance.current) |*current| if (!current.ended) {
            const moved = advanceTime(current.*, dt);
            current.time = moved.time;
            current.ended = moved.ended;
        };
        if (instance.previous) |*previous| {
            // A clip fading out keeps its pace but reports nothing: its events are the one replacing it's.
            previous.time = advanceTime(previous.*, dt).time;
            instance.fade_elapsed += dt;
            if (instance.fade_elapsed >= instance.fade_duration) instance.previous = null;
        }
        posePlaying(instance);
    }
    self.advanced.clearRetainingCapacity();
    return self.events.items;
}

/// The events `playing` passes moving on by `dt`, collected into `into`; nothing of it changed.
fn collectEvents(self: *RigSet, into: *std.ArrayList(Event), rig: Handle, playing: Playing, dt: f32) std.mem.Allocator.Error!void {
    if (playing.ended) return;
    const moved = advanceTime(playing, dt);
    const Collect = struct {
        into: *std.ArrayList(Event),
        allocator: std.mem.Allocator,
        rig: Handle,
        clip: *const Clip,
        failed: *bool,
        fn add(collect: @This(), event: Clip.Event) void {
            collect.into.append(collect.allocator, .{ .rig = collect.rig, .clip = collect.clip, .id = event.id }) catch {
                collect.failed.* = true;
            };
        }
    };
    var failed = false;
    const collect: Collect = .{ .into = into, .allocator = self.allocator, .rig = rig, .clip = playing.clip, .failed = &failed };
    const clip = playing.clip;
    if (moved.wraps == 0) {
        clip.findEvents(playing.time, moved.time, moved.ended, collect, Collect.add);
    } else {
        clip.findEvents(playing.time, clip.duration, false, collect, Collect.add);
        // A step longer than the clip passes all of it for each whole time round.
        for (1..moved.wraps) |_| clip.findEvents(0, clip.duration, false, collect, Collect.add);
        clip.findEvents(0, moved.time, false, collect, Collect.add);
    }
    if (failed) return error.OutOfMemory;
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
    const to_rig = Skeleton.invertAffine(instance.toWorld());
    for (instance.rig_targets, instance.ik_targets) |*in_rig, in_world| in_rig.* = if (in_world) |point| if (to_rig) |inverse| Skeleton.placePoint(inverse, point) else null else null;
    constraints.apply(instance.skeleton, pose, instance.rig_targets, instance.worlds);
    placePose(instance);
}

/// Each mesh a slot shows placed in the rig's frame by the bones' matrices, into room already made.
fn placePose(instance: *Instance) void {
    const skeleton = instance.skeleton;
    const to_frame = instance.toFrame();
    skeleton.computeSkinning(instance.worlds, to_frame, instance.skinning);
    instance.vertices.clearRetainingCapacity();
    for (instance.pose.attachments, instance.slot_vertices, skeleton.slots) |shown, *range, slot| {
        range.* = .{};
        const part = instance.attachment(shown orelse continue);
        const mesh = part.mesh orelse continue;
        range.* = .{ .start = @intCast(instance.vertices.items.len), .len = @intCast(mesh.vertices.len) };
        const placed = math.Matrix.mulMat(to_frame, math.Matrix.mulMat(instance.worlds[slot.bone], part.placement.mat4()));
        const out = instance.vertices.addManyAsSliceAssumeCapacity(mesh.vertices.len);
        Skeleton.placeMesh(mesh, placed, instance.skinning, instance.pose.findDeform(skeleton, shown.?), out);
    }
}

/// `bone`'s matrix in the world, as the last `update` posed it: its origin where the bone starts, its
/// x axis along it, in world units.
pub fn boneTransform(self: *const RigSet, handle: Handle, bone: u16) HandleError!math.Mat4f {
    const instance = try self.rigs.validate(handle);
    return math.Matrix.mulMat(instance.toWorld(), instance.worlds[bone]);
}

/// Where `bone`'s origin is in the rig's frame — scaled to world units, before its placement — as the
/// last update posed it: what a figure drawn in that frame measures a fade from.
pub fn boneOrigin(self: *const RigSet, handle: Handle, bone: u16) HandleError!math.Vec2f {
    const instance = try self.rigs.validate(handle);
    const matrix = math.Matrix.mulMat(instance.toFrame(), instance.worlds[bone]);
    return .{ .x = matrix[3][0], .y = matrix[3][1] };
}

/// The light of the rig's group at `group`, in degrees counterclockwise from +x in the group's
/// `light_space`, as the last update posed it: the rig's, unless a clip keys it.
pub fn groupLight(self: *const RigSet, handle: Handle, group: u8) HandleError!f32 {
    const instance = try self.rigs.validate(handle);
    return instance.pose.lights[group];
}

/// The point named `name` on the part `slot` shows, in the world — a blade's tip — or `null` when the
/// slot shows nothing or its part has no such point. A mesh's point is placed as a quad's, by its frame
/// and not by how its vertices bend: by the slot's bone and the part's placement, or a weighted mesh's
/// by its skin's bone.
pub fn findPoint(self: *const RigSet, handle: Handle, slot: u16, name: []const u8) HandleError!?math.Mat4f {
    const instance = try self.rigs.validate(handle);
    const shown = instance.pose.attachments[slot] orelse return null;
    const part = instance.attachment(shown);
    const point = for (part.points) |point| {
        if (std.mem.eql(u8, point.name, name)) break point;
    } else return null;
    const bone = if (part.mesh) |mesh| if (mesh.skin) |skin| skin.bone else null else null;
    const on_bone = math.Matrix.mulMat(instance.worlds[bone orelse instance.skeleton.slots[slot].bone], part.placement.mat4());
    const local = (Skeleton.Local{ .x = point.x, .y = point.y, .rotation = point.rotation }).mat4();
    return math.Matrix.mulMat(instance.toWorld(), math.Matrix.mulMat(on_bone, local));
}

/// What the rig draws, as the last `update` posed it, appended to `draws` in draw order: each slot
/// showing a part, in the rig's frame (`Draw`) — a mesh's vertices the set's own, valid until its next
/// `update`.
pub fn listDraws(self: *const RigSet, handle: Handle, allocator: std.mem.Allocator, draws: *std.ArrayList(Draw)) (HandleError || std.mem.Allocator.Error)!void {
    const instance = try self.rigs.validate(handle);
    const to_frame = instance.toFrame();
    try draws.ensureUnusedCapacity(allocator, instance.pose.order.len);
    for (instance.pose.order) |slot| {
        const shown = instance.pose.attachments[slot] orelse continue;
        const part = instance.attachment(shown);
        const shape: Draw.Shape = if (part.mesh != null) shape: {
            const range = instance.slot_vertices[slot];
            break :shape .{ .vertices = instance.vertices.items[range.start..][0..range.len] };
        } else .{ .matrix = math.Matrix.mulMat(to_frame, math.Matrix.mulMat(instance.worlds[instance.skeleton.slots[slot].bone], part.placement.mat4())) };
        draws.appendAssumeCapacity(.{ .slot = slot, .attachment = shown, .color = instance.pose.colors[slot], .look = instance.pose.looks[slot], .shape = shape });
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
        fixture.skeleton = try Skeleton.init(std.testing.allocator, rig, &Skeleton.testing.sizes, null);
        const file = try fixture.arena.allocator().create(@import("asset").RigClip);
        file.* = try @import("asset").RigClip.parse(fixture.arena.allocator(), clip_json);
        fixture.clip = try Clip.init(std.testing.allocator, &fixture.skeleton, file);
        fixture.set = .init(std.testing.allocator);
    }

    fn deinit(fixture: *Fixture) void {
        fixture.set.deinit();
        fixture.clip.deinit();
        fixture.skeleton.deinit();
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
    _ = try set.setPlacement(rig, (math.Transform2D{ .position = .{ .x = 100, .y = 0, .z = 0 } }).mat4());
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
    // The sword is the item slot's, the second.
    try std.testing.expectEqual(@as(u16, 1), draws.items[0].slot);
    try expectOrigin(.{ 1.7, 0 }, draws.items[0].shape.matrix);
    // The hand in the rig's frame, before its placement: 15 pixels, a tenth of a unit each.
    try std.testing.expectEqual(math.Vec2f{ .x = 1.5, .y = 0 }, try set.boneOrigin(rig, 2));

    // A part the game adds, swapped into the slot: drawn in its place, the rig's own unchanged.
    const added = try set.addAttachment(rig, .{ .placement = .{ .x = 3 }, .atlas = .fromInt(0x00000000_0000_4000_8000_000000000001), .sprite = "spear", .points = &.{} });
    try std.testing.expectEqual(@as(u16, 2), added);
    try set.setAttachment(rig, 1, added);
    _ = try set.update(0);
    draws.clearRetainingCapacity();
    try set.listDraws(rig, std.testing.allocator, &draws);
    try std.testing.expectEqual(added, draws.items[0].attachment);
    try expectOrigin(.{ 1.8, 0 }, draws.items[0].shape.matrix);
    try set.setAttachment(rig, 1, null);
    _ = try set.update(0);
    draws.clearRetainingCapacity();
    try set.listDraws(rig, std.testing.allocator, &draws);
    try std.testing.expectEqual(@as(usize, 0), draws.items.len);
}

fn expectVertex(expected: [2]f32, vertex: math.Vec2f) !void {
    try std.testing.expectApproxEqAbs(expected[0], vertex.x, 1e-4);
    try std.testing.expectApproxEqAbs(expected[1], vertex.y, 1e-4);
}

/// The test rig of meshes, made into a skeleton.
const MeshFixture = struct {
    arena: std.heap.ArenaAllocator,
    skeleton: Skeleton,

    fn init(fixture: *MeshFixture) !void {
        const asset = @import("asset");
        fixture.arena = .init(std.testing.allocator);
        errdefer fixture.arena.deinit();
        const rig = try fixture.arena.allocator().create(asset.Rig);
        rig.* = try asset.Rig.parse(fixture.arena.allocator(), Skeleton.testing.mesh_rig_json);
        fixture.skeleton = try Skeleton.init(std.testing.allocator, rig, &Skeleton.testing.mesh_sizes, null);
    }

    fn deinit(fixture: *MeshFixture) void {
        fixture.skeleton.deinit();
        fixture.arena.deinit();
    }
};

test "a mesh is drawn as its vertices in the rig's frame, placed by its slot's bone or its skin, deformed by a clip" {
    var fixture: MeshFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var set: RigSet = .init(std.testing.allocator);
    defer set.deinit();
    const rig = try set.add(&fixture.skeleton);
    // Placed far off: the vertices are in the rig's frame, which the placement does not reach.
    _ = try set.setPlacement(rig, (math.Transform2D{ .position = .{ .x = 100, .y = 0, .z = 0 } }).mat4());
    var draws: std.ArrayList(Draw) = .empty;
    defer draws.deinit(std.testing.allocator);
    try set.listDraws(rig, std.testing.allocator, &draws);
    try std.testing.expectEqual(@as(usize, 2), draws.items.len);
    // The body's skinned mesh at rest, a tenth of a unit a pixel: its vertices where they were laid out.
    const skinned = draws.items[0].shape.vertices;
    try std.testing.expectEqual(@as(usize, 3), skinned.len);
    try expectVertex(.{ 0.5, 0 }, skinned[0]);
    try expectVertex(.{ 0.5, 0.5 }, skinned[1]);
    // The cloth's grid on the top bone at (0, 10), moved 1 along it: its top-left vertex, 4 left of the
    // sprite's center and 2 up, is at (-3, 12) — (-0.3, 1.2).
    const grid = draws.items[1].shape.vertices;
    try std.testing.expectEqual(@as(usize, 6), grid.len);
    try expectVertex(.{ -0.3, 1.2 }, grid[0]);

    // The top turned a quarter by the game, and a clip moving the grid's first vertex 1 along the part's
    // own x: (-2, 2) on the bone, turned to (-2, -2), at (-2, 8).
    try set.setOverride(rig, 1, .{ .y = 10, .rotation = 90 });
    const asset = @import("asset");
    const file = try fixture.arena.allocator().create(asset.RigClip);
    file.* = try asset.RigClip.parse(fixture.arena.allocator(),
        \\{"format": "egg9.rig_clip", "version": 2, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 1,
        \\ "slots": [{"slot": "body", "deform": [{"attachment": "grid", "keys": [{"time": 0, "offsets": [[1, 0], [0, 0], [0, 0], [0, 0], [0, 0], [0, 0]]}]}]}]}
    );
    var clip = try Clip.init(std.testing.allocator, &fixture.skeleton, file);
    defer clip.deinit();
    try set.play(rig, &clip, .{ .speed = 0 });
    _ = try set.update(0);
    draws.clearRetainingCapacity();
    try set.listDraws(rig, std.testing.allocator, &draws);
    try expectVertex(.{ -0.2, 0.8 }, draws.items[1].shape.vertices[0]);
    // The skinned mesh's third vertex, at (5, 2), is 16/17 the root's, which has not moved, and 1/17
    // the top's, which takes it to (8, 15): (5 + 3/17, 2 + 13/17).
    try expectVertex(.{ (5 + 3.0 / 17.0) / 10.0, (2 + 13.0 / 17.0) / 10.0 }, draws.items[0].shape.vertices[2]);

    // A weighted mesh's point is placed by its skin's bone, the root, whatever slot shows it: shown by
    // the cloth, on the turned top, the tip is still 4 along the root — and placed in the world.
    try set.setAttachment(rig, 1, 0);
    _ = try set.update(0);
    try expectOrigin(.{ 100.4, 0 }, (try set.findPoint(rig, 1, "tip")).?);
    draws.clearRetainingCapacity();
    try set.listDraws(rig, std.testing.allocator, &draws);
    // Both slots now show the skinned mesh, each its own vertices, the same.
    try std.testing.expectEqual(@as(usize, 3), draws.items[1].shape.vertices.len);
    try std.testing.expect(draws.items[0].shape.vertices.ptr != draws.items[1].shape.vertices.ptr);
    try expectVertex(.{ 0.5, 0 }, draws.items[1].shape.vertices[0]);
}

test "a rig of meshes runs out of memory at every allocation, posed and placed whole or not at all" {
    var fixture: MeshFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    // A mesh far larger than the skeleton's, added by the game — past any room a list rounds up to:
    // room for it is made by the next update.
    var uvs: [256][2]f32 = undefined;
    var vertices: [uvs.len]math.Vec2f = undefined;
    for (&uvs, &vertices, 0..) |*uv, *vertex, index| {
        uv.* = .{ @floatFromInt(index % 16), @floatFromInt(index / 16) };
        vertex.* = .{ .x = uv[0], .y = uv[1] };
    }
    const triangles = [_][3]u16{ .{ 0, 1, 16 }, .{ 1, 17, 16 } };
    const big: Skeleton.Attachment = .{ .placement = .{}, .atlas = .fromInt(0x00000000_0000_4000_8000_000000000001), .sprite = "big", .points = &.{}, .mesh = .{ .vertices = &vertices, .uvs = &uvs, .triangles = &triangles } };
    var index: usize = 0;
    while (true) : (index += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = index });
        var set: RigSet = .init(failing.allocator());
        defer set.deinit();
        const rig = set.add(&fixture.skeleton) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        const added = set.addAttachment(rig, big) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        try set.setAttachment(rig, 0, added);
        const updated = if (set.update(0)) |_| true else |err| updated: {
            try std.testing.expectEqual(error.OutOfMemory, err);
            break :updated false;
        };
        // Whatever the update reached, what is drawn is one pose: each mesh with all its vertices.
        var draws: std.ArrayList(Draw) = .empty;
        defer draws.deinit(std.testing.allocator);
        try set.listDraws(rig, std.testing.allocator, &draws);
        for (draws.items) |draw| {
            const part = set.rigs.get(rig).?.attachment(draw.attachment);
            try std.testing.expectEqual(part.mesh.?.vertices.len, draw.shape.vertices.len);
        }
        try std.testing.expectEqual(if (updated) added else 0, draws.items[0].attachment);
        if (!failing.has_induced_failure) break;
    }
}

test "an update that runs out of memory moves no rig and loses no event: the next reports it" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const set = &fixture.set;
    const rig = try set.add(&fixture.skeleton);
    try set.play(rig, &fixture.clip, .{ .start = 0.4 });
    // The step passes `hit` at 0.5, and the event's room is the first thing it allocates.
    var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = 0 });
    set.allocator = failing.allocator();
    try std.testing.expectError(error.OutOfMemory, set.update(0.2));
    try std.testing.expectEqual(@as(f32, 0.4), (try set.playback(rig)).?.time);
    set.allocator = std.testing.allocator;
    const events = try set.update(0.2);
    try std.testing.expectEqual(@as(usize, 1), events.len);
    try std.testing.expectEqual(@as(u16, 1), events[0].id);
    try std.testing.expectApproxEqAbs(@as(f32, 0.6), (try set.playback(rig)).?.time, 1e-6);
}

/// The test rig of constraints, made into a skeleton (`Skeleton.testing.constraint_rig_json`): a tenth of
/// a unit a pixel, its chain bones 1 and 2, its hand 3 and its goal 4.
const ConstraintFixture = struct {
    arena: std.heap.ArenaAllocator,
    skeleton: Skeleton,

    const upper = 1;
    const lower = 2;
    const hand = 3;
    const goal = 4;

    fn init(fixture: *ConstraintFixture) !void {
        const asset = @import("asset");
        fixture.arena = .init(std.testing.allocator);
        errdefer fixture.arena.deinit();
        const rig = try asset.Rig.parse(fixture.arena.allocator(), Skeleton.testing.constraint_rig_json);
        fixture.skeleton = try Skeleton.init(std.testing.allocator, &rig, &.{}, null);
    }

    fn deinit(fixture: *ConstraintFixture) void {
        fixture.skeleton.deinit();
        fixture.arena.deinit();
    }
};

test "a rig stands with its constraints applied, after the game's overrides: an overridden target is reached, an overridden chain bent" {
    var fixture: ConstraintFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var set: RigSet = .init(std.testing.allocator);
    defer set.deinit();
    const rig = try set.add(&fixture.skeleton);
    // Added, the chain already reaches its goal at (10, 10): a tenth of a unit a pixel.
    try expectOrigin(.{ 1, 1 }, try set.boneTransform(rig, ConstraintFixture.hand));
    // The goal moved by the game to (10, -10): the chain follows it, bent counterclockwise — the joint at
    // (10, 0), the lower bone down. Overriding the upper bone does not hold it against the chain.
    try set.setOverride(rig, ConstraintFixture.goal, .{ .x = 10, .y = -10 });
    try set.setOverride(rig, ConstraintFixture.upper, .{ .rotation = 45 });
    _ = try set.update(0);
    try expectOrigin(.{ 1, -1 }, try set.boneTransform(rig, ConstraintFixture.hand));
    try expectOrigin(.{ 1, 0 }, try set.boneTransform(rig, ConstraintFixture.lower));
}

test "a game's ik target stands in place of the rig's, taken into the rig's space through its placement and scale, until cleared" {
    var fixture: ConstraintFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var set: RigSet = .init(std.testing.allocator);
    defer set.deinit();
    const rig = try set.add(&fixture.skeleton);
    // Placed at (100, 0) twice its size: a pixel is a fifth of a unit. (100, 3) is 15 pixels straight up
    // from the chain's start: the hand on it, and the joint where the law of cosines puts it — at
    // acos((100 + 225 - 100) / (2·10·15)) = acos(0.75) counterclockwise of straight up, 10·0.75 = 7.5
    // pixels up and 10·√(1 - 0.75²) = √43.75 to the left.
    _ = try set.setPlacement(rig, (math.Transform2D{ .position = .{ .x = 100, .y = 0, .z = 0 }, .scale = .{ .x = 2, .y = 2 } }).mat4());
    try set.setIkTarget(rig, 0, .{ .x = 100, .y = 3 });
    _ = try set.update(0);
    try expectOrigin(.{ 100, 3 }, try set.boneTransform(rig, ConstraintFixture.hand));
    try expectOrigin(.{ 100 - 0.2 * @sqrt(43.75), 1.5 }, try set.boneTransform(rig, ConstraintFixture.lower));
    // Cleared, the goal bone again: (10, 10) pixels, (102, 2) in the world.
    try set.setIkTarget(rig, 0, null);
    _ = try set.update(0);
    try expectOrigin(.{ 102, 2 }, try set.boneTransform(rig, ConstraintFixture.hand));
    // A placement scaled to nothing takes no target into the rig: the goal bone stands, the lower bone
    // pointing right (-90 from the upper) as it does for the goal.
    try set.setIkTarget(rig, 0, .{ .x = 100, .y = 3 });
    _ = try set.setPlacement(rig, (math.Transform2D{ .position = .{ .x = 100, .y = 0, .z = 0 }, .scale = .{ .x = 0, .y = 0 } }).mat4());
    _ = try set.update(0);
    try std.testing.expectApproxEqAbs(@as(f32, -90), set.rigs.get(rig).?.pose.locals[ConstraintFixture.lower].rotation, 1e-3);
}

test "a rig of constraints runs out of memory at every allocation, leaving nothing" {
    var fixture: ConstraintFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var index: usize = 0;
    while (true) : (index += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = index });
        var set: RigSet = .init(failing.allocator());
        defer set.deinit();
        const rig = set.add(&fixture.skeleton) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        try set.setIkTarget(rig, 0, .{ .x = 0, .y = 1.5 });
        _ = set.update(0) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        try expectOrigin(.{ 0, 1.5 }, try set.boneTransform(rig, ConstraintFixture.hand));
        if (!failing.has_induced_failure) break;
    }
}

test "a group's light is the rig's until a clip keys it, as the last update posed it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const asset = @import("asset");
    const rig_file = try asset.Rig.parse(arena.allocator(), Skeleton.testing.group_rig_json);
    var skeleton = try Skeleton.init(std.testing.allocator, &rig_file, &.{}, null);
    defer skeleton.deinit();
    const file = try asset.RigClip.parse(arena.allocator(), Clip.testing.group_clip_json);
    var clip = try Clip.init(std.testing.allocator, &skeleton, &file);
    defer clip.deinit();
    var set: RigSet = .init(std.testing.allocator);
    defer set.deinit();
    const rig = try set.add(&skeleton);
    try std.testing.expectEqual(@as(f32, 90), try set.groupLight(rig, 0));
    // Half a second in, the clip's light half way from 170° to −170°, through 180°.
    try set.play(rig, &clip, .{ .start = 0.5, .speed = 0 });
    _ = try set.update(0);
    try std.testing.expectApproxEqAbs(@as(f32, 180), try set.groupLight(rig, 0), 1e-4);
}

test "a playing clip's speed and time are changed where it is, with no restart and its fade kept" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const set = &fixture.set;
    const rig = try set.add(&fixture.skeleton);
    // Nothing playing: nothing to change.
    try std.testing.expectError(error.PlaybackMissing, set.setSpeed(rig, 1));
    try std.testing.expectError(error.PlaybackMissing, set.setTime(rig, 0));
    try std.testing.expectError(error.PlaybackMissing, set.advance(rig, 0));

    // Played fitted to half a second — twice its pace — then set back to its own: from where it got.
    try set.play(rig, &fixture.clip, .{ .duration = 0.5 });
    _ = try set.update(0.1);
    try set.setSpeed(rig, 1);
    _ = try set.update(0.1);
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), (try set.playback(rig)).?.time, 1e-6);
    try std.testing.expectError(error.PlaySpeedInvalid, set.setSpeed(rig, -1));
    try std.testing.expectError(error.PlaySpeedInvalid, set.setSpeed(rig, std.math.nan(f32)));

    // A looped clip wraps any time into its length, either way; the jump passes no event, `hit` at 0.5
    // and `start` at 0 among them.
    try set.setTime(rig, 1.25);
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), (try set.playback(rig)).?.time, 1e-6);
    try set.setTime(rig, -0.25);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), (try set.playback(rig)).?.time, 1e-6);
    try std.testing.expectEqual(@as(usize, 0), (try set.update(0)).len);
    try std.testing.expectError(error.PlayStartOutOfRange, set.setTime(rig, std.math.inf(f32)));

    // Played once: a time from 0 to its end, the end held; another refused.
    try set.play(rig, &fixture.clip, .{ .loop = false });
    try set.setTime(rig, 1);
    try std.testing.expect((try set.playback(rig)).?.ended);
    try set.setTime(rig, 0.5);
    try std.testing.expect(!(try set.playback(rig)).?.ended);
    try std.testing.expectError(error.PlayStartOutOfRange, set.setTime(rig, 1.5));
    try std.testing.expectError(error.PlayStartOutOfRange, set.setTime(rig, -0.1));

    // Fading in over a held clip: each acts on the clip fading in, and the fade keeps its own time — a
    // quarter through, 67.5 of the 90 the held clip turns the arm.
    try set.play(rig, &fixture.clip, .{ .start = 1, .speed = 0, .loop = false });
    _ = try set.update(0);
    try set.play(rig, &fixture.clip, .{ .start = 0, .speed = 0, .fade = 1 });
    _ = try set.update(0.25);
    try set.setSpeed(rig, 0);
    try set.setTime(rig, 0);
    try set.advance(rig, 0);
    const instance = set.rigs.get(rig).?;
    try std.testing.expectEqual(@as(f32, 0.25), instance.fade_elapsed);
    try std.testing.expectEqual(@as(f32, 1), instance.previous.?.time);
    _ = try set.update(0);
    try std.testing.expectApproxEqAbs(@as(f32, 67.5), instance.pose.locals[1].rotation, 1e-3);
}

test "a playing clip advanced by an amount reports each event it passes once, round a loop and at an end, in the next step" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const set = &fixture.set;
    const rig = try set.add(&fixture.skeleton);
    // Standing still but for what the game advances it by: `start` at 0, `hit` at 0.5.
    try set.play(rig, &fixture.clip, .{ .start = 0.75, .speed = 0 });
    _ = try set.update(0);
    // Across the seam, 0.75 to 0.25: `start` alone, reported by the next step and no other.
    try set.advance(rig, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), (try set.playback(rig)).?.time, 1e-6);
    const first = try set.update(1.0 / 60.0);
    try std.testing.expectEqual(@as(usize, 1), first.len);
    try std.testing.expectEqual(@as(u16, 0), first[0].id);
    try std.testing.expectEqual(@as(usize, 0), (try set.update(1.0 / 60.0)).len);
    // Once round from 0.25: `hit`, then `start`, each once, in order — and not scaled by the speed of 0.
    try set.advance(rig, 1);
    try set.advance(rig, 0);
    const round = try set.update(0);
    try std.testing.expectEqual(@as(usize, 2), round.len);
    try std.testing.expectEqual(@as(u16, 1), round[0].id);
    try std.testing.expectEqual(@as(u16, 0), round[1].id);
    try std.testing.expectError(error.PlayAdvanceInvalid, set.advance(rig, -0.1));
    try std.testing.expectError(error.PlayAdvanceInvalid, set.advance(rig, std.math.nan(f32)));

    // Played once from 0.25: to its end, passing `hit`, and held there; on from there, nothing.
    try set.play(rig, &fixture.clip, .{ .start = 0.25, .speed = 0, .loop = false });
    try set.advance(rig, 2);
    try std.testing.expect((try set.playback(rig)).?.ended);
    try std.testing.expectEqual(@as(f32, 1), (try set.playback(rig)).?.time);
    try set.advance(rig, 1);
    const ended = try set.update(0);
    try std.testing.expectEqual(@as(usize, 1), ended.len);
    try std.testing.expectEqual(@as(u16, 1), ended[0].id);

    // What a removed rig passed goes with it.
    try set.play(rig, &fixture.clip, .{ .start = 0.25, .speed = 0 });
    try set.advance(rig, 0.5);
    set.remove(rig);
    try std.testing.expectEqual(@as(usize, 0), (try set.update(0)).len);
}

test "an advance that runs out of memory moves nothing, and the advance after reports what it passes" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const rig = try fixture.set.add(&fixture.skeleton);
    try fixture.set.play(rig, &fixture.clip, .{ .start = 0.25, .speed = 0 });
    // Passing `hit` with no room to keep it: refused, the clip where it was.
    var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = 0 });
    const allocator = fixture.set.allocator;
    fixture.set.allocator = failing.allocator();
    const failed = fixture.set.advance(rig, 0.5);
    fixture.set.allocator = allocator;
    try std.testing.expectError(error.OutOfMemory, failed);
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), (try fixture.set.playback(rig)).?.time, 1e-6);
    try std.testing.expectEqual(@as(usize, 0), (try fixture.set.update(0)).len);
    try fixture.set.advance(rig, 0.5);
    const reported = try fixture.set.update(0);
    try std.testing.expectEqual(@as(usize, 1), reported.len);
    try std.testing.expectEqual(@as(u16, 1), reported[0].id);
}
