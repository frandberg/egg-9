const std = @import("std");
const assert = @import("asserts.zig").assert;

pub fn GenerationalStore(comptime tag: @EnumLiteral(), comptime Payload: type) type {
    return struct {
        const Self = @This();

        pub const Handle = struct {
            index: u32,
            generation: u32,

            pub fn eql(lhs: @This(), rhs: @This()) bool {
                return lhs.index == rhs.index and lhs.generation == rhs.generation;
            }

            pub fn format(self: @This(), writer: *std.Io.Writer) !void {
                try writer.print("{s}: {}/{}", .{ @tagName(tag), self.index, self.generation });
            }
        };

        const SlotState = union(enum) {
            occupied,
            free: ?u32,
        };

        const Slot = struct {
            generation: u32,
            state: SlotState,
            payload: Payload,
        };

        pub const Error = error{
            InvalidHandle,
            StaleHandle,
        };

        allocator: std.mem.Allocator,
        slots: std.MultiArrayList(Slot),
        first_free: ?u32,

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{
                .allocator = allocator,
                .slots = .empty,
                .first_free = null,
            };
        }

        pub fn deinit(self: *Self) void {
            self.slots.deinit(self.allocator);
            self.* = undefined;
        }

        pub fn add(self: *Self, payload: Payload) !Handle {
            if (self.first_free) |free_index| {
                const index: usize = free_index;
                const states = self.slots.items(.state);
                self.first_free = switch (states[index]) {
                    .free => |next| next,
                    .occupied => unreachable,
                };

                states[index] = .occupied;
                self.slots.items(.payload)[index] = payload;

                return .{
                    .index = free_index,
                    .generation = self.slots.items(.generation)[index],
                };
            }

            const index: u32 = @intCast(self.slots.len);
            try self.slots.append(self.allocator, .{
                .generation = 0,
                .state = .occupied,
                .payload = payload,
            });

            return .{
                .index = index,
                .generation = 0,
            };
        }

        pub fn remove(self: *Self, handle: Handle) void {
            const index = self.validate(handle) catch |err| {
                assert(false, "invalid {s} handle removal: {}", .{ @tagName(tag), err });
                return;
            };

            self.slots.items(.generation)[index] +%= 1;
            self.slots.items(.state)[index] = .{ .free = self.first_free };
            self.first_free = handle.index;
        }

        pub fn get(self: *const Self, handle: Handle) Error!Payload {
            return (try self.getConstPtr(handle)).*;
        }

        pub fn getPtr(self: *Self, handle: Handle) Error!*Payload {
            const index = try self.validate(handle);
            return &self.slots.items(.payload)[index];
        }

        pub fn getConstPtr(self: *const Self, handle: Handle) Error!*const Payload {
            const index = try self.validate(handle);
            return &self.slots.items(.payload)[index];
        }

        fn validate(self: *const Self, handle: Handle) Error!usize {
            if (handle.index >= self.slots.len) {
                return error.InvalidHandle;
            }

            const index: usize = handle.index;
            const generation = self.slots.items(.generation)[index];
            if (generation != handle.generation) {
                return error.StaleHandle;
            }

            switch (self.slots.items(.state)[index]) {
                .occupied => return index,
                .free => return error.InvalidHandle,
            }
        }
    };
}

test "generational store reuses holes and rejects stale handles" {
    const Store = GenerationalStore(.test_payload, u32);

    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const first = try store.add(10);
    const second = try store.add(20);

    try std.testing.expectEqual(@as(u32, 10), try store.get(first));
    try std.testing.expectEqual(@as(u32, 20), try store.get(second));

    store.remove(first);
    try std.testing.expectError(error.StaleHandle, store.get(first));

    const reused = try store.add(30);
    try std.testing.expectEqual(first.index, reused.index);
    try std.testing.expect(!first.eql(reused));
    try std.testing.expectEqual(@as(u32, 30), try store.get(reused));
    try std.testing.expectEqual(@as(u32, 20), try store.get(second));
}

test "generational store exposes mutable payload access" {
    const Payload = struct {
        value: u32,
    };
    const Store = GenerationalStore(.test_payload, Payload);

    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const handle = try store.add(.{ .value = 10 });
    (try store.getPtr(handle)).value = 15;

    try std.testing.expectEqual(@as(u32, 15), (try store.get(handle)).value);
}
