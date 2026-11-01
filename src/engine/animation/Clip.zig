//! An atlas animation resolved once: each step of a turn — the frame it shows and for how long — and
//! how many turns it plays. What a `StateMachine` keeps per state, so which frame shows at a time is an
//! array walk, never a look into the atlas. Owns its steps.
//!
//! **The play order is the atlas's** (`core.Assets.Atlas.Animation.findFrame`): the same frames at the
//! same times, worked out by the same arithmetic in the same order — so to the last bit — which its
//! test checks against it.

const std = @import("std");
const core = @import("core");

const Clip = @This();

pub const Step = struct {
    /// The atlas frame showing.
    frame: u32,
    /// How long it shows, in seconds.
    seconds: f32,
};

/// One turn's steps, in order.
steps: []Step,
/// How long one turn lasts, in seconds: the steps' times summed in order.
turn: f32,
/// Turns played before it rests; 0 forever.
repeat: u32,
/// Where a finished one rests: a forward or reverse one on its last frame, a ping-pong where it
/// began.
resting: u32,

pub const Frame = core.Assets.Atlas.Animation.Frame;

/// `animation`'s steps worked out, in `allocator`.
pub fn fromAnimation(allocator: std.mem.Allocator, animation: core.Assets.Atlas.Animation) std.mem.Allocator.Error!Clip {
    const count = animation.countSteps();
    const steps = try allocator.alloc(Step, count);
    var turn: f32 = 0;
    for (steps, 0..) |*step, index| {
        const frame = animation.findFrameOfStep(@intCast(index));
        step.* = .{ .frame = frame, .seconds = animation.measureFrame(frame) };
        turn += step.seconds;
    }
    return .{
        .steps = steps,
        .turn = turn,
        .repeat = animation.tag.repeatCount(),
        .resting = switch (animation.tag.direction) {
            .forward, .reverse => steps[count - 1].frame,
            .pingpong, .pingpong_reverse => steps[0].frame,
        },
    };
}

pub fn deinit(self: Clip, allocator: std.mem.Allocator) void {
    allocator.free(self.steps);
}

/// The frame showing `seconds` after the clip started.
pub fn findFrame(self: Clip, seconds: f32) Frame {
    const elapsed = @max(seconds, 0);
    if (self.repeat > 0 and elapsed >= self.turn * @as(f32, @floatFromInt(self.repeat))) return .{ .index = self.resting, .finished = true };
    var within = @mod(elapsed, self.turn);
    for (self.steps) |step| {
        if (within < step.seconds) return .{ .index = step.frame, .finished = false };
        within -= step.seconds;
    }
    // Rounding at the turn's very end.
    return .{ .index = self.steps[self.steps.len - 1].frame, .finished = false };
}

test "a clip shows what its atlas animation shows, at every time, looping, ping-ponging and resting" {
    const asset = @import("asset");
    const layout: asset.AtlasLayout = .{
        .frames = &.{
            .{ .filename = "a", .frame = .{ .x = 0, .y = 0, .w = 1, .h = 1 }, .duration = 100 },
            .{ .filename = "b", .frame = .{ .x = 1, .y = 0, .w = 1, .h = 1 }, .duration = 50 },
            .{ .filename = "c", .frame = .{ .x = 2, .y = 0, .w = 1, .h = 1 }, .duration = 200 },
        },
        .meta = .{ .image = "p.png", .size = .{ .w = 4, .h = 1 }, .frameTags = &.{
            .{ .name = "loop", .from = 0, .to = 2 },
            .{ .name = "bounce", .from = 0, .to = 2, .direction = .pingpong },
            .{ .name = "back", .from = 0, .to = 2, .direction = .reverse, .repeat = "2" },
            .{ .name = "once", .from = 1, .to = 2, .direction = .pingpong, .repeat = "1" },
        } },
    };
    const atlas: core.Assets.Atlas = .{ .page = .next(), .layout = &layout, .pixels_per_unit = 1, .filter = .nearest };
    for (0..layout.meta.frameTags.len) |tag| {
        const animation = atlas.animation(@intCast(tag)).?;
        const clip = try fromAnimation(std.testing.allocator, animation);
        defer clip.deinit(std.testing.allocator);
        var seconds: f32 = 0;
        while (seconds < 3) : (seconds += 0.013) {
            try std.testing.expectEqual(animation.findFrame(seconds), clip.findFrame(seconds));
        }
    }
}
