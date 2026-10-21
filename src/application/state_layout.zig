//! A hash of a type's layout in memory, for telling whether code built since a value was made can read
//! it: a host keeping a game's state across a reload of the game's code (`library.GameApi.state_layout`)
//! keeps it only when the hash is the same.
//!
//! **Every type is walked, the engine's and std's too.** Within one fingerprint (`library.fingerprint`)
//! those are the same in both builds, so they hash the same; walking them anyway costs about a second
//! on the platformer example's game library, and buys a check that cannot be fooled. Telling the game's
//! types apart by name does not work: a file's struct is named for its file alone (`Game`, `Game.Live`),
//! with no module in the name.
//!
//! **A type is hashed by its shape, not its name**: its kind, size, alignment, and per field its
//! name, offset and type, recursively — so a field added, removed, reordered, renamed or retyped
//! anywhere the state reaches changes the hash, and a type renamed with the same fields does not. The
//! walk follows pointers, slices, optionals, arrays and error unions, and the element types of the std
//! containers that keep elements as bytes: a hash map's `KV`, an array hash map's `Data`, and the element
//! a `MultiArrayList` returns from `get`. A type seen before is hashed by when it was first seen, so a
//! type that points at itself ends.

const std = @import("std");

/// The layout hash of `T` and every type it reaches.
pub fn hashLayout(comptime T: type) u64 {
    return comptime blk: {
        @setEvalBranchQuota(100_000_000);
        var walk: Walk = .{};
        walk.visit(T);
        break :blk walk.hasher.final();
    };
}

const Walk = struct {
    hasher: std.hash.Wyhash = .init(0),
    seen: []const type = &.{},

    fn add(comptime self: *Walk, comptime bytes: []const u8) void {
        self.hasher.update(bytes);
        self.hasher.update(&.{0});
    }

    fn addNumber(comptime self: *Walk, comptime value: anytype) void {
        self.add(std.fmt.comptimePrint("{d}", .{value}));
    }

    fn visit(comptime self: *Walk, comptime T: type) void {
        for (self.seen, 0..) |seen, index| if (seen == T) return self.add(std.fmt.comptimePrint("seen {d}", .{index}));
        self.seen = self.seen ++ [_]type{T};

        const info = @typeInfo(T);
        self.add(@tagName(info));
        switch (info) {
            .@"struct" => |container| {
                self.addSize(T);
                self.add(@tagName(container.layout));
                for (container.field_names, container.field_types, container.field_attrs) |name, FieldType, attrs| {
                    self.add(name);
                    if (attrs.@"comptime") {
                        self.add("comptime");
                    } else {
                        self.addNumber(@bitOffsetOf(T, name));
                    }
                    self.visit(FieldType);
                }
                self.visitElements(T);
            },
            .@"union" => |container| {
                self.addSize(T);
                if (container.tag_type) |tag| self.visit(tag);
                for (container.field_names, container.field_types) |name, FieldType| {
                    self.add(name);
                    self.visit(FieldType);
                }
            },
            .@"enum" => |enumeration| {
                self.visit(enumeration.tag_type);
                for (enumeration.field_names, enumeration.field_values) |name, value| {
                    self.add(name);
                    self.addNumber(value);
                }
            },
            .error_set => |set| if (set.error_names) |names| {
                for (names) |name| self.add(name);
            } else self.add("anyerror"),
            .error_union => |error_union| {
                self.visit(error_union.error_set);
                self.visit(error_union.payload);
            },
            .pointer => |pointer| {
                self.add(@tagName(pointer.size));
                self.visit(pointer.child);
            },
            .optional => |optional| self.visit(optional.child),
            .array => |array| {
                self.addNumber(array.len);
                self.visit(array.child);
            },
            .vector => |vector| {
                self.addNumber(vector.len);
                self.visit(vector.child);
            },
            // A function's type is its signature, which its name spells.
            else => self.add(@typeName(T)),
        }
    }

    fn addSize(comptime self: *Walk, comptime T: type) void {
        self.addNumber(@sizeOf(T));
        self.addNumber(@alignOf(T));
    }

    /// The element types a std container keeps as bytes, which its fields do not show.
    fn visitElements(comptime self: *Walk, comptime T: type) void {
        if (@hasDecl(T, "KV") and @TypeOf(T.KV) == type) self.visit(T.KV);
        if (@hasDecl(T, "Data") and @TypeOf(T.Data) == type) self.visit(T.Data);
        if (std.mem.startsWith(u8, @typeName(T), "multi_array_list.MultiArrayList(") and @hasDecl(T, "get")) {
            self.visit(@typeInfo(@TypeOf(T.get)).@"fn".return_type.?);
        }
    }
};

const Enemy = struct { x: f32, y: f32, health: u32 };
const EnemyWider = struct { x: f32, y: f32, health: u64 };
const EnemyMore = struct { x: f32, y: f32, health: u32, armour: u32 };
const EnemyReordered = struct { y: f32, x: f32, health: u32 };
const EnemyRenamed = struct { x: f32, y: f32, hp: u32 };
const Foe = struct { x: f32, y: f32, health: u32 };

test "the same layout hashes the same, whatever the type is called" {
    try std.testing.expectEqual(hashLayout(Enemy), hashLayout(Enemy));
    try std.testing.expectEqual(hashLayout(Enemy), hashLayout(Foe));
}

test "a field added, retyped, reordered or renamed changes the hash" {
    const base = hashLayout(Enemy);
    try std.testing.expect(base != hashLayout(EnemyMore));
    try std.testing.expect(base != hashLayout(EnemyWider));
    try std.testing.expect(base != hashLayout(EnemyReordered));
    try std.testing.expect(base != hashLayout(EnemyRenamed));
}

test "a change is seen through slices, pointers, optionals and arrays" {
    const State = struct { enemies: []Enemy, boss: ?*Enemy, squad: [3]Enemy };
    const Changed = struct { enemies: []EnemyMore, boss: ?*Enemy, squad: [3]Enemy };
    const ChangedPointer = struct { enemies: []Enemy, boss: ?*EnemyWider, squad: [3]Enemy };
    try std.testing.expect(hashLayout(State) != hashLayout(Changed));
    try std.testing.expect(hashLayout(State) != hashLayout(ChangedPointer));
}

test "a change is seen inside the containers that keep elements as bytes" {
    const InMap = struct { map: std.AutoHashMapUnmanaged(u32, Enemy) };
    const InMapChanged = struct { map: std.AutoHashMapUnmanaged(u32, EnemyMore) };
    try std.testing.expect(hashLayout(InMap) != hashLayout(InMapChanged));
    const InArrayMap = struct { map: std.AutoArrayHashMapUnmanaged(u32, Enemy) };
    const InArrayMapChanged = struct { map: std.AutoArrayHashMapUnmanaged(u32, EnemyMore) };
    try std.testing.expect(hashLayout(InArrayMap) != hashLayout(InArrayMapChanged));
    const InColumns = struct { list: std.MultiArrayList(Enemy) };
    const InColumnsChanged = struct { list: std.MultiArrayList(EnemyMore) };
    try std.testing.expect(hashLayout(InColumns) != hashLayout(InColumnsChanged));
    const InList = struct { list: std.ArrayList(Enemy) };
    const InListChanged = struct { list: std.ArrayList(EnemyReordered) };
    try std.testing.expect(hashLayout(InList) != hashLayout(InListChanged));
}

test "a type that points at itself ends" {
    const Node = struct { value: u32, next: ?*@This() };
    try std.testing.expectEqual(hashLayout(Node), hashLayout(Node));
}

test "a file's own struct is walked like any other, though its name names no module" {
    // `Game` and `Game.Live` are what a game's file struct and a type in it are called.
    const Game = struct { io: std.Io.Threaded, count: u32 };
    const GameGrown = struct { io: std.Io.Threaded, count: u32, lives: u32 };
    try std.testing.expect(hashLayout(Game) != hashLayout(GameGrown));
}
