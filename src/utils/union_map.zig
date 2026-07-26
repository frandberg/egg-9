const std = @import("std");
pub fn ArrayUnionMap(comptime K: type, comptime U: type) type {
    return BaseUnionMap(K, U, true);
}

pub fn UnionMap(comptime K: type, comptime U: type) type {
    return BaseUnionMap(K, U, false);
}

fn BaseUnionMap(comptime K: type, comptime U: type, arraymap: bool) type {
    const union_info: std.builtin.Type.Union = switch (@typeInfo(U)) {
        .@"union" => |u| u,
        else => @compileError("UnionStore can only be used with union types"),
    };

    if (union_info.tag_type == null) {
        @compileError("UnionStore requires a tagged union");
    }

    return struct {
        key_to_handle_map: KeyToHandleMap,
        arrays: Arrays,
        count: usize,

        pub const empty = Self{
            .key_to_handle_map = .empty,
            .arrays = .{},
            .count = 0,
        };

        const Arrays = makeArraysT();
        const Tag = union_info.tag_type.?;
        const Field = std.meta.FieldEnum(U);
        const KeyHash = u64;

        const Handle = struct {
            index: u32,
            tag: Tag,
        };

        const KeyToHandleMap = if (arraymap) std.array_hash_map.Auto(KeyHash, Handle) else std.AutoHashMapUnmanaged(KeyHash, Handle);

        const Self = @This();

        pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
            self.key_to_handle_map.deinit(allocator);
            inline for (comptime std.meta.fieldNames(Tag)) |name| {
                const array = &@field(self.arrays, name);
                array.deinit(allocator);
            }
        }

        pub fn put(self: *Self, allocator: std.mem.Allocator, key: K, value: U) !void {
            const key_hash = hashKey(key);
            switch (value) {
                inline else => |v, tag| {
                    var array = self.arrayForTag(tag);
                    const handle = Handle{
                        .index = @intCast(array.len),
                        .tag = tag,
                    };
                    try self.key_to_handle_map.put(allocator, key_hash, handle);
                    try array.append(allocator, .{ .key_hash = key_hash, .value = v });
                },
            }
            self.count += 1;
        }

        pub fn remove(self: *Self, key: K) void {
            const key_hash = hashKey(key);

            const handle = if (arraymap)
                self.key_to_handle_map.fetchSwapRemove(key_hash)
            else
                self.key_to_handle_map.fetchRemove(key_hash) orelse return;

            switch (handle.tag) {
                inline else => |t| {
                    const array = self.arrayForTag(t);
                    array.swapRemove(handle.index);
                    if (handle.index < array.len) {
                        const new_key_hash = array.items(.key_hash)[handle.index];
                        const new_handle = self.key_to_handle_map.getPtr(new_key_hash).?;
                        new_handle.index = handle.index;
                    }
                    self.count -= 1;
                },
            }
        }

        pub fn get(self: *const Self, key: K) ?U {
            const key_hash = hashKey(key);
            const handle = self.key_to_handle_map.get(key_hash) orelse return null;
            switch (handle.tag) {
                inline else => |tag| {
                    const array = self.arrayForTag_c(tag);
                    return @unionInit(U, @tagName(tag), array.items(.value)[handle.index]);
                },
            }
        }

        pub fn getPtr(self: *Self, key: K) ?*U {
            const key_hash = hashKey(key);
            const handle = self.key_to_handle_map.get(key_hash) orelse return null;
            const array = self.arrayForTag(handle.tag);
            return &array.items[handle.index];
        }

        pub fn items(self: *const Self, comptime tag: Tag) []TypeFromTag(tag) {
            return self.arrayForTag_c(tag).items(.value);
        }

        fn arrayForTag(self: *Self, comptime tag: Tag) *fieldType(tag) {
            return &@field(self.arrays, @tagName(tag));
        }

        fn arrayForTag_c(self: *const Self, comptime tag: Tag) *const fieldType(tag) {
            return &@field(self.arrays, @tagName(tag));
        }

        fn TypeFromTag(comptime tag: Tag) type {
            const index: comptime_int = @intFromEnum(tag);
            return union_info.fields[index].type;
        }

        fn hashKey(key: K) KeyHash {
            var hasher = std.hash.Wyhash.init(0);
            std.hash.autoHash(&hasher, key);
            return hasher.final();
        }

        fn fieldType(comptime tag: Tag) type {
            const ElemType = struct { key_hash: KeyHash, value: TypeFromTag(tag) };
            return std.MultiArrayList(ElemType);
        }

        fn makeArraysT() type {
            const field_names = std.meta.fieldNames(Tag);
            var field_types: [union_info.fields.len]type = undefined;
            var field_attributes: [union_info.fields.len]std.builtin.Type.StructField.Attributes = undefined;

            for (field_names, 0..) |name, i| {
                field_types[i] = fieldType(@field(Tag, name));
                const default_value_ptr: field_types[i] = .empty;
                field_attributes[i] = .{
                    .default_value_ptr = &default_value_ptr,
                };
            }

            return @Struct(.auto, null, field_names, &field_types, &field_attributes);
        }
    };
}

test UnionMap {
    const U = union(enum) {
        x: u32,
        y: f64,
        z: bool,
    };

    const a = U{ .x = 42 };
    const b = U{ .y = 3.14 };
    const c = U{ .z = true };
    const d = U{ .x = 100 };

    const allocator = std.testing.allocator;

    var union_map: ArrayUnionMap(u32, U) = .empty;
    defer union_map.deinit(allocator);

    try union_map.put(allocator, 1, a);
    try union_map.put(allocator, 2, b);
    try union_map.put(allocator, 3, c);
    try union_map.put(allocator, 4, d);

    try std.testing.expectEqual(4, union_map.count);
    try std.testing.expectEqual(a, union_map.get(1).?);
    try std.testing.expectEqual(b, union_map.get(2).?);
    try std.testing.expectEqual(c, union_map.get(3).?);
    try std.testing.expectEqual(d, union_map.get(4).?);

    try std.testing.expectEqualSlices(u32, union_map.items(.x), &[_]u32{ 42, 100 });

    union_map.remove(4);
    try std.testing.expect(union_map.get(4) == null);
}
