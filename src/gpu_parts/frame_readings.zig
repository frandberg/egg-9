//! Which frame each frame slot's readings are — a set of pass times' samples, a set of counters' values
//! — so a read is a finished frame's whole, never a canceled frame's nor one still running.

const std = @import("std");

/// A set's readings per frame slot: which slots the frame recording asked for the set on, which
/// submitted frame each slot holds, and the newest finished frame kept when its slot was asked for
/// again before anyone read it (`src/metal/CLAUDE.md`, pass times).
pub fn FrameReadings(comptime frames: u32) type {
    return struct {
        /// Per frame slot: whether the frame recording asked for the set there.
        recording: [frames]bool = @splat(false),
        /// Per frame slot: the submitted frame that asked for the set there, once it was submitted.
        submitted: [frames]?Submitted = @splat(null),
        /// The frame whose readings the set's owner kept (`begin`).
        kept: ?u64 = null,

        const Self = @This();

        pub const Submitted = struct {
            /// The graphics queue's value its submission signals.
            ticket: u64,
            /// The frame's number.
            frame: u64,
        };

        /// The newest finished frame there is to read: the one kept, or a slot's.
        pub const Newest = union(enum) {
            kept: u64,
            slot: struct { index: usize, frame: u64 },
        };

        /// The frame recording asks for the set on `slot` for the first time — after `isRecording` says
        /// it has not. The frame the slot held, when it is newer than the one kept, is returned: its
        /// readings are still in the slot, for the owner to keep and then say so (`keep`). That frame
        /// has finished: a frame begins on a slot only once the one before it there has.
        pub fn begin(self: *Self, slot: usize) ?u64 {
            const held = self.submitted[slot];
            self.recording[slot] = true;
            self.submitted[slot] = null;
            const done = held orelse return null;
            if (self.kept) |kept| if (kept >= done.frame) return null;
            return done.frame;
        }

        pub fn isRecording(self: *const Self, slot: usize) bool {
            return self.recording[slot];
        }

        /// The owner kept `frame`'s readings, which `begin` returned.
        pub fn keep(self: *Self, frame: u64) void {
            self.kept = frame;
        }

        /// The frame recording was submitted, signaling `ticket` as frame number `frame`: the slots it
        /// asked for hold that frame.
        pub fn commit(self: *Self, ticket: u64, frame: u64) void {
            for (&self.recording, &self.submitted) |*recording, *submitted| {
                if (!recording.*) continue;
                submitted.* = .{ .ticket = ticket, .frame = frame };
                recording.* = false;
            }
        }

        /// The frame recording was canceled: nothing it asked for ran.
        pub fn cancel(self: *Self) void {
            self.recording = @splat(false);
        }

        /// The newest frame that asked for the set and has finished — the graphics queue past
        /// `completed` — a slot's or the one kept; `null` when none has.
        pub fn findNewest(self: *const Self, completed: u64) ?Newest {
            var newest: ?Newest = null;
            for (self.submitted, 0..) |submitted, index| {
                const done = submitted orelse continue;
                if (done.ticket > completed) continue;
                if (newest == null or done.frame > newest.?.slot.frame) newest = .{ .slot = .{ .index = index, .frame = done.frame } };
            }
            if (self.kept) |kept| if (newest == null or kept > newest.?.slot.frame) return .{ .kept = kept };
            return newest;
        }
    };
}

const TestReadings = FrameReadings(2);

test "a slot holds its frame once submitted, and none while the frame runs or after a cancel" {
    var readings: TestReadings = .{};
    try std.testing.expectEqual(@as(?u64, null), readings.begin(0));
    readings.commit(10, 1);
    // Submitted and not yet finished: nothing to read.
    try std.testing.expectEqual(@as(?TestReadings.Newest, null), readings.findNewest(9));
    try std.testing.expectEqual(TestReadings.Newest{ .slot = .{ .index = 0, .frame = 1 } }, readings.findNewest(10).?);

    // A canceled frame's slot never holds it.
    _ = readings.begin(1);
    readings.cancel();
    readings.commit(11, 2);
    try std.testing.expectEqual(TestReadings.Newest{ .slot = .{ .index = 0, .frame = 1 } }, readings.findNewest(11).?);
}

test "the newest finished frame is read, a slot's or the one kept when its slot was asked for again" {
    var readings: TestReadings = .{};
    _ = readings.begin(0);
    readings.commit(10, 1);
    _ = readings.begin(1);
    readings.commit(11, 2);
    try std.testing.expectEqual(TestReadings.Newest{ .slot = .{ .index = 1, .frame = 2 } }, readings.findNewest(11).?);

    // Slot 1 asked for again: frame 2 is returned to keep, newer than anything kept.
    try std.testing.expectEqual(@as(?u64, 2), readings.begin(1));
    readings.keep(2);
    try std.testing.expectEqual(TestReadings.Newest{ .kept = 2 }, readings.findNewest(11).?);

    // Slot 0's frame 1 is older than the one kept: not returned to keep over it.
    try std.testing.expectEqual(@as(?u64, null), readings.begin(0));
    readings.commit(12, 3);
    try std.testing.expectEqual(TestReadings.Newest{ .slot = .{ .index = 0, .frame = 3 } }, readings.findNewest(12).?);
}
