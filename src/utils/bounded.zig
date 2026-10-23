//! Fixed-capacity containers stored inline: a value holding one owns no memory, so copying it is a
//! `memcpy` and nothing ever needs freeing.
//!
//! What an authored scene entity uses for a name or a short list. An owned slice would give the entity
//! ownership semantics — copying it would create two owners of the same bytes, and every destroy
//! path would need a free — and a fat entity's main strength is having none of that. Overflowing the
//! capacity is `error.CapacityExceeded`, never a silent truncation: cutting a string at a byte limit
//! can split a UTF-8 character, and dropping list items loses data the caller believed it stored.
//!
//! **The unused tail is `undefined`, so compare with `eql`, not by bytes.** Two values with the same
//! contents can differ past `len`. Keeping the tail zeroed would make whole-struct `==` work only for
//! element types that have a valid zero value, and would cost a write on every `pop`.
//!
//! These exist because `std` has no bounded array.

const std = @import("std");

pub fn BoundedArray(comptime T: type, comptime N: comptime_int) type {
    return struct {
        const Self = @This();

        /// What `isBoundedArray` reads to recognise this type — together with an identity check, so
        /// another type declaring the same names cannot opt in by accident.
        pub const Element = T;
        pub const capacity = N;
        /// The smallest integer that counts to `N`, so a short array does not pay for a `usize`.
        pub const Len = std.math.IntFittingRange(0, N);

        buffer: [N]T = undefined,
        len: Len = 0,

        pub fn fromSlice(items: []const T) error{CapacityExceeded}!Self {
            var result: Self = .{};
            try result.appendSlice(items);
            return result;
        }

        pub fn slice(self: *Self) []T {
            return self.buffer[0..self.len];
        }

        pub fn constSlice(self: *const Self) []const T {
            return self.buffer[0..self.len];
        }

        pub fn append(self: *Self, item: T) error{CapacityExceeded}!void {
            if (self.len == N) return error.CapacityExceeded;
            self.buffer[self.len] = item;
            self.len += 1;
        }

        /// All or nothing: on overflow nothing is appended.
        pub fn appendSlice(self: *Self, items: []const T) error{CapacityExceeded}!void {
            if (items.len > N - self.len) return error.CapacityExceeded;
            @memcpy(self.buffer[self.len..][0..items.len], items);
            self.len += @intCast(items.len);
        }

        pub fn pop(self: *Self) ?T {
            if (self.len == 0) return null;
            self.len -= 1;
            return self.buffer[self.len];
        }

        pub fn clear(self: *Self) void {
            self.len = 0;
        }

        /// The item at `index` taken out, those after it moved down one: the order kept.
        pub fn orderedRemove(self: *Self, index: usize) T {
            std.debug.assert(index < self.len);
            const removed = self.buffer[index];
            std.mem.copyForwards(T, self.buffer[index .. self.len - 1], self.buffer[index + 1 .. self.len]);
            self.len -= 1;
            return removed;
        }

        /// The contents only — never the tail, which is `undefined`.
        pub fn eql(a: Self, b: Self) bool {
            if (a.len != b.len) return false;
            for (a.buffer[0..a.len], b.buffer[0..b.len]) |x, y| {
                if (!std.meta.eql(x, y)) return false;
            }
            return true;
        }
    };
}

/// A `BoundedArray(u8, N)` that is a string: a scene file holds it as a JSON string rather than an
/// array of numbers.
///
/// The capacity is in **bytes**, and the type does not police UTF-8 — it is a byte buffer. The scene
/// save checks UTF-8 at the one point it matters, since a JSON string must be valid.
pub fn BoundedString(comptime N: comptime_int) type {
    return struct {
        const Self = @This();

        pub const capacity = N;

        bytes: BoundedArray(u8, N) = .{},

        pub fn fromText(text_value: []const u8) error{CapacityExceeded}!Self {
            return .{ .bytes = try .fromSlice(text_value) };
        }

        pub fn text(self: *const Self) []const u8 {
            return self.bytes.constSlice();
        }

        /// All or nothing: on overflow the old text is kept.
        pub fn set(self: *Self, text_value: []const u8) error{CapacityExceeded}!void {
            self.bytes = try .fromSlice(text_value);
        }

        pub fn eql(a: Self, b: Self) bool {
            return a.bytes.eql(b.bytes);
        }
    };
}

/// Whether `T` is a `BoundedArray` — by identity, not by its declarations: another type declaring
/// `Element` and `capacity` is not walked as a container it is not. One definition for every walk
/// over authored values: the scene serializer's, the value walks', an inspector's.
pub fn isBoundedArray(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "Element") or !@hasDecl(T, "capacity")) return false;
    return T == BoundedArray(T.Element, T.capacity);
}

/// Whether `T` is a `BoundedString`, by identity.
pub fn isBoundedString(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "capacity") or @hasDecl(T, "Element")) return false;
    return T == BoundedString(T.capacity);
}

test "bounded strings and arrays are recognised by identity, not by shape" {
    try std.testing.expect(comptime isBoundedString(BoundedString(8)));
    try std.testing.expect(comptime !isBoundedString(BoundedArray(u8, 8)));
    try std.testing.expect(comptime isBoundedArray(BoundedArray(u8, 8)));
    try std.testing.expect(comptime !isBoundedArray(struct {
        pub const Element = u8;
        pub const capacity = 8;
    }));
}

test "appending past capacity fails and leaves the contents alone" {
    var list: BoundedArray(u32, 2) = .{};
    try list.append(1);
    try list.append(2);
    try std.testing.expectError(error.CapacityExceeded, list.append(3));
    try std.testing.expectEqualSlices(u32, &.{ 1, 2 }, list.constSlice());

    // `appendSlice` is all or nothing, not "as much as fits".
    var partial: BoundedArray(u32, 3) = try .fromSlice(&.{1});
    try std.testing.expectError(error.CapacityExceeded, partial.appendSlice(&.{ 2, 3, 4 }));
    try std.testing.expectEqualSlices(u32, &.{1}, partial.constSlice());
}

test "construction from too much input fails" {
    try std.testing.expectError(error.CapacityExceeded, BoundedArray(u8, 2).fromSlice("abc"));
    try std.testing.expectError(error.CapacityExceeded, BoundedString(4).fromText("hello"));

    var name = try BoundedString(4).fromText("ok");
    try std.testing.expectError(error.CapacityExceeded, name.set("too long"));
    try std.testing.expectEqualStrings("ok", name.text());
}

test "pop and clear" {
    var list: BoundedArray(u8, 4) = try .fromSlice("ab");
    try std.testing.expectEqual(@as(?u8, 'b'), list.pop());
    try std.testing.expectEqual(@as(?u8, 'a'), list.pop());
    try std.testing.expectEqual(@as(?u8, null), list.pop());

    try list.appendSlice("xyz");
    list.clear();
    try std.testing.expectEqual(@as(usize, 0), list.constSlice().len);
}

test "an item removed from the middle keeps the order of the rest" {
    var list = try BoundedArray(u8, 4).fromSlice(&.{ 1, 2, 3, 4 });
    try std.testing.expectEqual(@as(u8, 2), list.orderedRemove(1));
    try std.testing.expectEqualSlices(u8, &.{ 1, 3, 4 }, list.constSlice());
    try std.testing.expectEqual(@as(u8, 4), list.orderedRemove(2));
    try std.testing.expectEqualSlices(u8, &.{ 1, 3 }, list.constSlice());
}

test "eql compares contents, not the tail" {
    // The same contents with different bytes past `len`: `a`'s tail is zeroed by hand, `b` still
    // holds the 'z' it popped.
    const a: BoundedArray(u8, 4) = .{ .buffer = .{ 'x', 'y', 0, 0 }, .len = 2 };
    var b: BoundedArray(u8, 4) = try .fromSlice("xyz");
    _ = b.pop();
    try std.testing.expectEqual(@as(u8, 'z'), b.buffer[2]);
    try std.testing.expect(a.eql(b));

    try std.testing.expect(!a.eql(try .fromSlice("xz")));
    try std.testing.expect(!a.eql(try .fromSlice("x")));
    try std.testing.expect((try BoundedString(8).fromText("hi")).eql(try .fromText("hi")));
}

test "the length is the smallest integer that counts to the capacity" {
    try std.testing.expectEqual(u6, BoundedArray(u8, 32).Len);
    try std.testing.expectEqual(@as(usize, 33), @sizeOf(BoundedString(32)));
}
