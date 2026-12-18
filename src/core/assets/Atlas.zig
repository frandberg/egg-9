//! A loaded sprite atlas, as `Assets.atlas` hands it back: the page texture, its normal page if it has
//! one, and its layout resolved into normalized texture coordinates — the format's page pixels become
//! texture coordinates here, since the format itself (`asset.AtlasLayout`) is pure `std`.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const Gpu = @import("../gpu/gpu.zig");

const Atlas = @This();

/// The page texture.
page: Gpu.Texture.Handle,
/// The page's normal map, laid out as the page is (`atlas.MetaData.normal_map`) — linear, each texel a
/// sprite's surface normal — or `null` for an atlas without one, whose sprites are lit flat.
normal_page: ?Gpu.Texture.Handle = null,
layout: *const asset.AtlasLayout,
/// Atlas pixels per world unit: the scale every sprite of it is drawn at (`atlas.MetaData`).
pixels_per_unit: f32,
/// How its sprites are sampled (`atlas.MetaData.filter`).
filter: Gpu.Sampler.Filter,

/// One sprite, ready to draw.
pub const Sprite = struct {
    /// Where to sample in the page, normalized. Already transposed when `rotated`, so this is the
    /// rect the pixels actually occupy.
    uv: math.Rectf,
    /// Where the surviving content sits inside the untrimmed sprite, normalized, in **image
    /// convention** — origin top-left, y increasing downward, matching `uv`. Use `transform` rather
    /// than applying this by hand; world +y is up, so it needs a flip.
    local: math.Rectf,
    /// The sprite's untrimmed pixel size — the bounds it should occupy regardless of what trimming
    /// removed.
    size: math.Size2Du,
    /// The page stores this sprite turned 90° clockwise. Pass to `Renderer2D.Quad.source_rotated`.
    rotated: bool,

    /// The transform to draw this sprite with, given the transform its *untrimmed* bounds would use.
    ///
    /// Trimming strips transparent border, so drawing the content at the untrimmed transform would
    /// stretch it to fill bounds it no longer spans. The content is instead shrunk and offset to sit
    /// exactly where it did before the border was removed — which is what makes a trimmed and an
    /// untrimmed export of the same art render identically.
    ///
    /// The unit quad spans [-0.5, 0.5] with +y up, while `local` counts y downward from the top, so
    /// the vertical center is `0.5 - (y + h/2)` where the horizontal one is `(x + w/2) - 0.5`. That
    /// asymmetry is the flip, and it lives here so no caller has to rediscover it.
    pub fn transform(self: Sprite, base: math.Transform2D) math.Transform2D {
        const center_x = (self.local.origin.x + self.local.size.width * 0.5) - 0.5;
        const center_y = 0.5 - (self.local.origin.y + self.local.size.height * 0.5);

        // A point of the base's quad, so scaled into its units and turned by its rotation — otherwise a
        // rotated sprite's trimmed content drifts off its own center.
        const center = base.apply(.{ .x = center_x, .y = center_y });

        var result = base;
        result.scale.x = base.scale.x * self.local.size.width;
        result.scale.y = base.scale.y * self.local.size.height;
        result.position.x = center.x;
        result.position.y = center.y;
        return result;
    }

    /// Where the page's pixels go at the sprite's top-left, top-right, bottom-right and bottom-left
    /// corners when it is drawn upright — what an image drawn by a UI needs, since an image's two
    /// corners cannot say a rotation.
    ///
    /// The page holds a rotated sprite turned 90° clockwise (`asset.AtlasLayout.Frame.rotated`), so its
    /// upright top-left is the page rect's top-right, and each corner after it one step on: the CPU
    /// copy of the shift the sprite pass makes per vertex (`batch.vert`'s `(corner + 3) % 4`, whose
    /// corners go the other way round). Change one, change both.
    pub fn pageCorners(self: Sprite) [4]math.Vec2f {
        const left = self.uv.origin.x;
        const top = self.uv.origin.y;
        const right = left + self.uv.size.width;
        const bottom = top + self.uv.size.height;
        const page = [4]math.Vec2f{
            .{ .x = left, .y = top },
            .{ .x = right, .y = top },
            .{ .x = right, .y = bottom },
            .{ .x = left, .y = bottom },
        };
        if (!self.rotated) return page;
        return .{ page[1], page[2], page[3], page[0] };
    }
};

pub fn spriteCount(self: Atlas) u32 {
    return @intCast(self.layout.frames.len);
}

/// The sprite at `index`, or `null` if the atlas has no such sprite.
///
/// Indices come from the generated `<atlas>_sprites` namespace, so an out-of-range one normally
/// means the layout changed without the build being re-run.
pub fn sprite(self: Atlas, index: u32) ?Sprite {
    if (index >= self.layout.frames.len) return null;
    const frame = self.layout.frames[index];

    const page_width: f32 = @floatFromInt(self.layout.meta.size.w);
    const page_height: f32 = @floatFromInt(self.layout.meta.size.h);
    const footprint = frame.pageFootprint();

    const content = frame.contentRect();
    const untrimmed = frame.untrimmedSize();
    const untrimmed_width: f32 = @floatFromInt(untrimmed.w);
    const untrimmed_height: f32 = @floatFromInt(untrimmed.h);

    return .{
        .uv = .{
            .origin = .{
                .x = @as(f32, @floatFromInt(frame.frame.x)) / page_width,
                .y = @as(f32, @floatFromInt(frame.frame.y)) / page_height,
            },
            .size = .{
                .width = @as(f32, @floatFromInt(footprint.w)) / page_width,
                .height = @as(f32, @floatFromInt(footprint.h)) / page_height,
            },
        },
        .local = .{
            .origin = .{
                .x = @as(f32, @floatFromInt(content.x)) / untrimmed_width,
                .y = @as(f32, @floatFromInt(content.y)) / untrimmed_height,
            },
            .size = .{
                .width = @as(f32, @floatFromInt(content.w)) / untrimmed_width,
                .height = @as(f32, @floatFromInt(content.h)) / untrimmed_height,
            },
        },
        .size = .{ .width = untrimmed.w, .height = untrimmed.h },
        .rotated = frame.rotated,
    };
}

/// The index of the sprite with this name, for callers choosing from data rather than by a
/// generated constant. A linear scan — see `asset.AtlasLayout.find`.
pub fn find(self: Atlas, name: []const u8) ?u32 {
    return self.layout.find(name);
}

/// The index of the animation — the layout's frame tag — with this name, for callers choosing from
/// data rather than by a generated `<atlas>_animations` constant.
pub fn findAnimation(self: Atlas, name: []const u8) ?u32 {
    return self.layout.findTag(name);
}

/// The animation at `index`, or `null` if the atlas has no such animation.
pub fn animation(self: Atlas, index: u32) ?Animation {
    if (index >= self.layout.meta.frameTags.len) return null;
    return .{ .layout = self.layout, .tag = self.layout.meta.frameTags[index] };
}

/// One animation: a frame tag of the layout, and which of its frames shows at a time — the format's
/// play rules, answered once, so whatever plays one (`renderer2d.sprite.Playback`) keeps only a
/// clock.
pub const Animation = struct {
    layout: *const asset.AtlasLayout,
    tag: asset.AtlasLayout.FrameTag,

    pub const Frame = struct {
        /// The atlas frame showing — for `Atlas.sprite`.
        index: u32,
        /// A repeating animation has played every time it was told to and holds its last frame.
        finished: bool,
    };

    /// The frame showing `seconds` after the animation started.
    ///
    /// **The play order is Aseprite's.** `forward` runs `from` to `to`, `reverse` the other way;
    /// `pingpong` runs there and back with each end shown once per turn — 0 1 2 1, then 0 again — and
    /// `pingpong_reverse` the same from `to`. A repeated animation stops after that many turns: a
    /// forward or reverse one on its last frame, a ping-pong back where it started.
    pub fn findFrame(self: Animation, seconds: f32) Frame {
        const found = findStep(self, measureStep, .{ .count = self.countSteps(), .turn = self.measureTurn(), .repeat = self.tag.repeatCount(), .resting = self.findRestingStep() }, seconds);
        return .{ .index = self.findFrameOfStep(found.step), .finished = found.finished };
    }

    /// A turn's steps as timed: how many, how long they last in all — summed in order — how many turns
    /// are played, 0 forever, and the step a finished one rests on.
    pub const Timing = struct {
        count: u32,
        turn: f32,
        repeat: u32,
        resting: u32,
    };

    /// The step of a turn showing `seconds` after the start, each step `step` shown for
    /// `measure(steps, step)` seconds: the play order's timing, written once for an animation read
    /// through its tag and for one whose steps were resolved ahead (`engine.animation.Clip`), so both
    /// show the same step at the same time to the last bit.
    pub fn findStep(steps: anytype, comptime measure: fn (@TypeOf(steps), u32) f32, timing: Timing, seconds: f32) struct { step: u32, finished: bool } {
        const elapsed = @max(seconds, 0);
        if (timing.repeat > 0 and elapsed >= timing.turn * @as(f32, @floatFromInt(timing.repeat))) return .{ .step = timing.resting, .finished = true };
        var within = @mod(elapsed, timing.turn);
        for (0..timing.count) |step| {
            const shown = measure(steps, @intCast(step));
            if (within < shown) return .{ .step = @intCast(step), .finished = false };
            within -= shown;
        }
        // Rounding at the turn's very end.
        return .{ .step = timing.count - 1, .finished = false };
    }

    /// Where a finished animation rests: a forward or reverse one on its last step, a ping-pong where it
    /// began.
    pub fn findRestingStep(self: Animation) u32 {
        return switch (self.tag.direction) {
            .forward, .reverse => self.countSteps() - 1,
            .pingpong, .pingpong_reverse => 0,
        };
    }

    fn measureStep(self: Animation, step: u32) f32 {
        return self.measureFrame(self.findFrameOfStep(step));
    }

    /// How many frames one turn shows: the tag's frames, or there and back for a ping-pong.
    pub fn countSteps(self: Animation) u32 {
        const frames = self.tag.frameCount();
        return switch (self.tag.direction) {
            .forward, .reverse => frames,
            .pingpong, .pingpong_reverse => if (frames == 1) 1 else 2 * frames - 2,
        };
    }

    /// The atlas frame at `step` of a turn.
    pub fn findFrameOfStep(self: Animation, step: u32) u32 {
        const last = self.tag.frameCount() - 1;
        const there_and_back = if (step <= last) step else 2 * last - step;
        const offset = switch (self.tag.direction) {
            .forward => step,
            .reverse => last - step,
            .pingpong => there_and_back,
            .pingpong_reverse => last - there_and_back,
        };
        return self.tag.from + offset;
    }

    /// How long atlas frame `frame` shows, in seconds.
    pub fn measureFrame(self: Animation, frame: u32) f32 {
        return @as(f32, @floatFromInt(self.layout.frames[frame].duration)) / 1000;
    }

    /// How long one turn lasts, in seconds.
    fn measureTurn(self: Animation) f32 {
        var total: f32 = 0;
        for (0..self.countSteps()) |step| total += self.measureStep(@intCast(step));
        return total;
    }
};

/// The frame-shapes fixture (`frame_shapes_test_atlas.json`): plain, trimmed, rotated, and rotated-and-
/// trimmed frames, the conventions this engine picks rather than reads from the format.
const test_layout_json = @embedFile("atlas_test_layout");

fn testAtlas(allocator: std.mem.Allocator) !Atlas {
    const layout = try allocator.create(asset.AtlasLayout);
    layout.* = try asset.AtlasLayout.parse(allocator, test_layout_json);
    return .{ .page = .next(), .layout = layout, .pixels_per_unit = 100, .filter = .linear };
}

fn expectApprox(expected: f32, actual: f32) !void {
    try std.testing.expectApproxEqAbs(expected, actual, 1e-5);
}

test "an untrimmed, unrotated sprite maps straight onto its page rect" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const atlas = try testAtlas(arena.allocator());

    const plain = atlas.sprite(atlas.find("plain").?).?;
    try expectApprox(0.0, plain.uv.origin.x);
    try expectApprox(0.0, plain.uv.origin.y);
    try expectApprox(30.0 / 64.0, plain.uv.size.width);
    try expectApprox(30.0 / 64.0, plain.uv.size.height);
    try std.testing.expect(!plain.rotated);

    // Nothing was trimmed, so the content fills its bounds and the transform is the one it was given.
    const base: math.Transform2D = .{
        .position = .{ .x = 0.25, .y = -0.5, .z = 0.1 },
        .rotation = 0,
        .scale = .{ .x = 0.3, .y = 0.3 },
    };
    const placed = plain.transform(base);
    try expectApprox(base.position.x, placed.position.x);
    try expectApprox(base.position.y, placed.position.y);
    try expectApprox(base.scale.x, placed.scale.x);
    try expectApprox(base.scale.y, placed.scale.y);
}

test "a rotated sprite's uv is its page footprint, not its frame" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const atlas = try testAtlas(arena.allocator());

    const turned = atlas.sprite(atlas.find("rotated").?).?;
    try std.testing.expect(turned.rotated);

    // The frame declares 12x26 — the *unrotated* sprite — while the pixels occupy 26x12 in the
    // page. Reading `frame` literally here is the mistake this pins down.
    try expectApprox(26.0 / 64.0, turned.uv.size.width);
    try expectApprox(12.0 / 64.0, turned.uv.size.height);
    try expectApprox(0.0, turned.uv.origin.x);
    try expectApprox(32.0 / 64.0, turned.uv.origin.y);

    // The sprite is still 12 wide and 26 tall to everyone above this layer.
    try std.testing.expectEqual(@as(u32, 12), turned.size.width);
    try std.testing.expectEqual(@as(u32, 26), turned.size.height);
}

test "a trimmed sprite keeps its untrimmed bounds and offsets its content upward" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const atlas = try testAtlas(arena.allocator());

    const plain = atlas.sprite(atlas.find("plain").?).?;
    const trimmed = atlas.sprite(atlas.find("trimmed").?).?;

    // Both came from a 30x30 sprite, so a caller sizing by `size` gives them identical bounds even
    // though the trimmed one stores 20x14 of pixels.
    try std.testing.expectEqual(plain.size, trimmed.size);

    const base: math.Transform2D = .{
        .position = .{ .x = 0, .y = 0, .z = 0 },
        .rotation = 0,
        .scale = .{ .x = 0.3, .y = 0.3 },
    };
    const placed = trimmed.transform(base);

    // Content is 20 wide with 5px margins either side, so it stays horizontally centered.
    try expectApprox(0.0, placed.position.x);
    // Vertically it has 4px above and 12px below, so it sits *above* center. `spriteSourceSize.y`
    // counts downward from the sprite's top while world +y is up — get that flip backwards and this
    // is -0.04 instead, which is the whole reason this expectation is signed.
    try expectApprox(0.04, placed.position.y);

    try expectApprox(0.3 * 20.0 / 30.0, placed.scale.x);
    try expectApprox(0.3 * 14.0 / 30.0, placed.scale.y);
}

test "an out of range sprite index misses rather than reading past the layout" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const atlas = try testAtlas(arena.allocator());

    try std.testing.expectEqual(@as(u32, 4), atlas.spriteCount());
    try std.testing.expectEqual(@as(?Sprite, null), atlas.sprite(4));
    try std.testing.expectEqual(@as(?u32, null), atlas.find("absent"));
}

fn cornerTestSprite(rotated: bool) Sprite {
    return .{
        .uv = .{ .origin = .{ .x = 0.25, .y = 0.5 }, .size = .{ .width = 0.25, .height = 0.125 } },
        .local = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 1, .height = 1 } },
        .size = .{ .width = 16, .height = 32 },
        .rotated = rotated,
    };
}

test "an upright sprite's page corners are its page rect's" {
    const corners = cornerTestSprite(false).pageCorners();
    try std.testing.expectEqual(math.Vec2f{ .x = 0.25, .y = 0.5 }, corners[0]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.5, .y = 0.625 }, corners[2]);
}

test "a sprite stored turned clockwise has its top-left at the page rect's top-right" {
    const corners = cornerTestSprite(true).pageCorners();
    // Turning the stored pixels back counterclockwise: what is now at the page's top-right was the
    // sprite's top-left, its bottom-right the sprite's top-right, and so on round.
    try std.testing.expectEqual(math.Vec2f{ .x = 0.5, .y = 0.5 }, corners[0]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.5, .y = 0.625 }, corners[1]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.25, .y = 0.625 }, corners[2]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.25, .y = 0.5 }, corners[3]);
}

/// Three frames of 100, 200 and 100 ms, and a tag over all three played as `direction`, `repeat` times.
fn testAnimation(direction: asset.AtlasLayout.Direction, repeat: ?[]const u8) Animation {
    const frames = struct {
        const all = [_]asset.AtlasLayout.Frame{
            .{ .filename = "a", .frame = .{ .x = 0, .y = 0, .w = 1, .h = 1 }, .duration = 100 },
            .{ .filename = "b", .frame = .{ .x = 1, .y = 0, .w = 1, .h = 1 }, .duration = 200 },
            .{ .filename = "c", .frame = .{ .x = 2, .y = 0, .w = 1, .h = 1 }, .duration = 100 },
        };
        const layout: asset.AtlasLayout = .{ .frames = &all, .meta = .{ .image = "p.png", .size = .{ .w = 3, .h = 1 } } };
    };
    return .{ .layout = &frames.layout, .tag = .{ .name = "t", .from = 0, .to = 2, .direction = direction, .repeat = repeat } };
}

fn expectFrames(animation_under_test: Animation, times: []const f32, frames: []const u32) !void {
    for (times, frames) |time, frame| {
        const shown = animation_under_test.findFrame(time);
        if (shown.index != frame) {
            std.debug.print("at {d}s: frame {d}, expected {d}\n", .{ time, shown.index, frame });
            return error.TestUnexpectedFrame;
        }
    }
}

test "a forward animation shows each frame for its own duration, then loops" {
    // 0–0.1 a, 0.1–0.3 b, 0.3–0.4 c; 0.4 is a again.
    try expectFrames(testAnimation(.forward, null), &.{ 0, 0.099, 0.1, 0.299, 0.3, 0.399, 0.4, 0.55 }, &.{ 0, 0, 1, 1, 2, 2, 0, 1 });
}

test "a reverse animation runs from its last frame" {
    // c 0–0.1, b 0.1–0.3, a 0.3–0.4.
    try expectFrames(testAnimation(.reverse, null), &.{ 0, 0.1, 0.299, 0.3, 0.4 }, &.{ 2, 1, 1, 0, 2 });
}

test "a ping-pong shows each end once a turn" {
    // a 0–0.1, b 0.1–0.3, c 0.3–0.4, b 0.4–0.6; a again at 0.6, not twice.
    try expectFrames(testAnimation(.pingpong, null), &.{ 0, 0.2, 0.35, 0.45, 0.6, 0.65 }, &.{ 0, 1, 2, 1, 0, 0 });
    // From the far end: c, b, a, b.
    try expectFrames(testAnimation(.pingpong_reverse, null), &.{ 0, 0.2, 0.35, 0.45, 0.6 }, &.{ 2, 1, 0, 1, 2 });
}

test "a repeated animation stops after its turns: forward on its last frame, a ping-pong where it began" {
    const twice = testAnimation(.forward, "2");
    try std.testing.expect(!twice.findFrame(0.79).finished);
    const done = twice.findFrame(0.8);
    try std.testing.expect(done.finished);
    try std.testing.expectEqual(@as(u32, 2), done.index);
    try std.testing.expectEqual(@as(u32, 2), twice.findFrame(5).index);
    const bounced = testAnimation(.pingpong, "1").findFrame(0.6);
    try std.testing.expect(bounced.finished);
    try std.testing.expectEqual(@as(u32, 0), bounced.index);
}

test "an animation is found by name, and an index past the tags is none" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const atlas = try testAtlas(arena.allocator());
    // The frame-shapes fixture has no tags.
    try std.testing.expectEqual(@as(?u32, null), atlas.findAnimation("idle"));
    try std.testing.expectEqual(@as(?Animation, null), atlas.animation(0));
}
