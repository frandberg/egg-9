//! An atlas animation resolved once: each step of a turn — the frame it shows and for how long — and
//! how many turns it plays. What a `StateMachine` keeps per state, so which frame shows at a time is an
//! array walk, never a look into the atlas. Owns its steps.
//!
//! **The play order is the atlas's** (`core.Assets.Atlas.Animation`): its steps resolved from it, and
//! timed by its `findStep` — so the same frames at the same times to the last bit, which its test
//! checks against it.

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
/// The step a finished one rests on (`Animation.findRestingStep`).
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
        .resting = animation.findRestingStep(),
    };
}

pub fn deinit(self: Clip, allocator: std.mem.Allocator) void {
    allocator.free(self.steps);
}

/// The frame showing `seconds` after the clip started.
pub fn findFrame(self: Clip, seconds: f32) Frame {
    const found = core.Assets.Atlas.Animation.findStep(self, measureStep, .{ .count = @intCast(self.steps.len), .turn = self.turn, .repeat = self.repeat, .resting = self.resting }, seconds);
    return .{ .index = self.steps[found.step].frame, .finished = found.finished };
}

fn measureStep(self: Clip, step: u32) f32 {
    return self.steps[step].seconds;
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
