const std = @import("std");

pub fn ArrayMap(comptime K: type, comptime V: type, comptime max_count: comptime_int) type {
    return struct {
        const Self = @This();
        keys: [max_count]K,
        values: [max_count]V,
        count: u32,

        pub const empty = Self{
            .keys = undefined,
            .values = undefined,
            .count = 0,
        };

        pub fn put(self: *Self, key: K, value: V) !void {
            comptime if (max_count == 0) {
                @compileError("cant use this array map when max count is 0");
            };
            if (self.count >= max_count) {
                return error.OutOfSpace;
            }
            self.keys[self.count] = key;
            self.values[self.count] = value;
            self.count += 1;
        }

        pub fn remove(self: *Self, key: K) void {
            const index = self.indexOf(key) orelse return;

            for (index..self.count - 1) |i| {
                self.keys[i] = self.keys[i + 1];
                self.values[i] = self.values[i + 1];
            }
        }

        pub fn swapRemove(self: *Self, key: K) void {
            const index = self.indexOf(key) orelse return;
            self.keys[index] = self.keys[self.count - 1];
            self.values[index] = self.values[self.count - 1];
        }

        pub fn get(self: *const Self, key: K) ?V {
            if (self.indexOf(key)) |index| {
                return self.values[index];
            }
            return null;
        }

        pub fn getPtr(self: *Self, key: K) ?*V {
            if (self.indexOf(key)) |index| {
                return &self.values[index];
            }
            return null;
        }

        pub fn keySlice(self: *const Self) []const K {
            return self.keys[0..self.count];
        }

        pub fn valueSlice(self: *const Self) []const V {
            return self.values[0..self.count];
        }

        pub fn indexOf(self: *const Self, key: K) ?u32 {
            for (self.keys[0..self.count], 0..) |k, i| {
                if (std.meta.eql(k, key)) {
                    return i;
                }
            }
            return null;
        }
    };
}
