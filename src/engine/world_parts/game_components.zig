//! A live world's game components: the plain-data structs a game declares for its entities, each kept in
//! a sparse set of its own — its values packed beside the ids holding them, and a slot per entity index
//! pointing into them — read from each spawned entity's authored `game` component and dropped with the
//! entity. A world reaches them for its game (`World2D.With`); what they mean is the game's alone.

const std = @import("std");
const GameComponents = @import("../scene/GameComponents.zig");
const serialize = @import("../scene/storage/serialize.zig");

const log = std.log.scoped(.engine);

/// The game components `Components` declares — a struct whose fields are the components, each field's
/// name the key a scene file holds it under (`"game": { "<name>": … }`) and its type the component —
/// for entities named by `Id`, a `SlotHandle`.
///
/// A component type follows the rules every authored value does (`engine.scene.storage`): plain data,
/// an entity named by its `EntityUuid`, an asset by its handle, text as a `BoundedString`. One that could
/// never be read from a file is a compile error here, naming the field.
pub fn GameSets(comptime Id: type, comptime Components: type) type {
    const info = switch (@typeInfo(Components)) {
        .@"struct" => |info| info,
        else => @compileError("game components: " ++ @typeName(Components) ++ " must be a struct whose fields are the components"),
    };
    if (info.is_tuple) @compileError("game components: the components need field names — they are the keys a scene file holds them under");
    for (info.field_attrs, info.field_names) |attrs, name| {
        if (attrs.@"comptime") @compileError("game components: '" ++ name ++ "' is a comptime field, not a component");
    }
    if (comptime serialize.findUnsupportedReason(Components, "game")) |reason| @compileError(reason);
    const names = info.field_names;
    const types = info.field_types;

    return struct {
        const Self = @This();

        /// A game component's name, as an enum: `.health`, `.node`.
        pub const Component = std.meta.FieldEnum(Components);

        pub fn Type(comptime component: Component) type {
            return @FieldType(Components, @tagName(component));
        }

        /// What reading an entity's game components fails with: a value its type refuses, or out of
        /// memory. Nothing, for a game declaring none: it reads nothing.
        pub const SpawnError = if (names.len == 0) error{} else std.mem.Allocator.Error || serialize.ReadError;
        /// What giving an entity a game component fails with: an entity removed, or out of memory.
        pub const PutError = std.mem.Allocator.Error || error{EntityHandleStale};

        const Sets = blk: {
            var field_types: [names.len]type = undefined;
            var field_attrs: [names.len]std.builtin.Type.Struct.FieldAttributes = undefined;
            for (types, &field_types, &field_attrs) |T, *field_type, *attrs| {
                field_type.* = Set(T);
                const empty: Set(T) = .{};
                attrs.* = .{ .default_value_ptr = &empty };
            }
            break :blk @Struct(.auto, null, names, &field_types, &field_attrs);
        };

        allocator: std.mem.Allocator,
        sets: Sets = .{},
        /// By entity index: the generation of the entity living there, `null` for none — what a write
        /// is checked against, so a removed entity is never given a value.
        live: std.ArrayList(?u32) = .empty,

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            inline for (names) |name| @field(self.sets, name).deinit(self.allocator);
            self.live.deinit(self.allocator);
        }

        /// `id`'s `component`, or `null` when it has none or is removed. Valid until that component
        /// is given to or taken from any entity.
        pub fn get(self: *Self, id: Id, comptime component: Component) ?*Type(component) {
            return self.of(component).get(id);
        }

        pub fn constGet(self: *const Self, id: Id, comptime component: Component) ?*const Type(component) {
            return @constCast(self).of(component).get(id);
        }

        pub fn has(self: *const Self, id: Id, comptime component: Component) bool {
            return @constCast(self).of(component).find(id) != null;
        }

        /// `id` given `value` as its `component`, replacing the one it has. Errors:
        /// `error.EntityHandleStale` for an entity removed.
        pub fn put(self: *Self, id: Id, comptime component: Component, value: Type(component)) PutError!void {
            if (!self.isLive(id)) return error.EntityHandleStale;
            try self.of(component).put(self.allocator, id, value);
        }

        /// `id`'s `component` taken away. Whether it had one.
        pub fn remove(self: *Self, id: Id, comptime component: Component) bool {
            return self.of(component).remove(id);
        }

        /// How many entities have a `component`.
        pub fn count(self: *const Self, comptime component: Component) usize {
            return @constCast(self).of(component).ids.items.len;
        }

        /// Every entity having a `component`, and each one's: `ids[i]` holds `values[i]`, in no order
        /// to rely on. Valid until that component is given to or taken from any entity.
        pub fn all(self: *Self, comptime component: Component) All(Type(component)) {
            const set = self.of(component);
            return .{ .ids = set.ids.items, .values = set.values.items };
        }

        pub fn All(comptime T: type) type {
            return struct { ids: []const Id, values: []T };
        }

        /// Every entity having all of `wanted`, as its id and a pointer to each:
        /// `query(&.{ .mob, .health })` yields `.{ .id, .mob, .health }`. Walks the first named and
        /// looks the rest up, so the rarest first walks least. Valid until one it names is given to or
        /// taken from any entity.
        pub fn query(self: *Self, comptime wanted: []const Component) Query(wanted) {
            return .{ .sets = self };
        }

        pub fn Query(comptime wanted: []const Component) type {
            if (wanted.len == 0) @compileError("query: name at least one game component");
            return struct {
                sets: *Self,
                index: usize = 0,

                pub const Item = blk: {
                    var item_names: [wanted.len + 1][]const u8 = undefined;
                    var item_types: [wanted.len + 1]type = undefined;
                    var item_attrs: [wanted.len + 1]std.builtin.Type.Struct.FieldAttributes = @splat(.{});
                    item_names[0] = "id";
                    item_types[0] = Id;
                    for (wanted, 1..) |component, i| {
                        item_names[i] = @tagName(component);
                        item_types[i] = *Type(component);
                    }
                    break :blk @Struct(.auto, null, &item_names, &item_types, &item_attrs);
                };

                pub fn next(it: *@This()) ?Item {
                    const first = it.sets.of(wanted[0]);
                    candidates: while (it.index < first.ids.items.len) {
                        const i = it.index;
                        it.index += 1;
                        var item: Item = undefined;
                        item.id = first.ids.items[i];
                        @field(item, @tagName(wanted[0])) = &first.values.items[i];
                        inline for (wanted[1..]) |component| {
                            @field(item, @tagName(component)) = it.sets.of(component).get(item.id) orelse continue :candidates;
                        }
                        return item;
                    }
                    return null;
                }
            };
        }

        /// `id`, a new entity, read from its authored `game` component: each game component the game
        /// declares into its set — a field the file lacks taking its default — and one it does not
        /// declare logged and skipped, `label` naming the entity. On an error nothing of it is kept.
        pub fn spawn(self: *Self, id: Id, authored: *const GameComponents, label: []const u8) SpawnError!void {
            if (names.len == 0) {
                var members = authored.iterator();
                while (members.next()) |member| log.warn("{s}: the game declares no game components; \"{s}\" is skipped", .{ label, member.name });
                return;
            }
            if (id.index >= self.live.items.len) try self.live.appendNTimes(self.allocator, null, id.index + 1 - self.live.items.len);
            self.live.items[id.index] = id.generation;
            errdefer self.removeEntity(id);
            var arena_state: std.heap.ArenaAllocator = .init(self.allocator);
            defer arena_state.deinit();
            const arena = arena_state.allocator();
            var members = authored.iterator();
            members: while (members.next()) |member| {
                inline for (names, types) |name, T| if (std.mem.eql(u8, member.name, name)) {
                    // Numbers stay text until the field's type reads them, as a scene's are.
                    const json = std.json.parseFromSliceLeaky(std.json.Value, arena, member.json, .{ .parse_numbers = false }) catch |err| switch (err) {
                        error.OutOfMemory => |e| return e,
                        // `GameComponents` holds only JSON it wrote.
                        else => unreachable,
                    };
                    var diagnostics: serialize.Diagnostics = .{};
                    const value = serialize.readValue(T, "game." ++ name, arena, json, &diagnostics) catch |err| {
                        log.warn("{s}: game component \"{s}\" cannot be read {f}: {t}", .{ label, name, diagnostics, err });
                        return err;
                    };
                    try @field(self.sets, name).put(self.allocator, id, value);
                    continue :members;
                };
                log.warn("{s}: \"{s}\" is not a game component the game declares; skipped", .{ label, member.name });
            }
        }

        /// Every game component `id` has, dropped: the entity is gone.
        pub fn removeEntity(self: *Self, id: Id) void {
            if (names.len == 0) return;
            inline for (names) |name| _ = @field(self.sets, name).remove(id);
            if (self.isLive(id)) self.live.items[id.index] = null;
        }

        fn isLive(self: *const Self, id: Id) bool {
            return id.index < self.live.items.len and self.live.items[id.index] == id.generation;
        }

        fn of(self: *Self, comptime component: Component) *Set(Type(component)) {
            return &@field(self.sets, @tagName(component));
        }

        /// One game component's values, packed, beside the entity holding each, and a slot per entity
        /// index saying where in them its value is: a lookup is two reads, and a removal moves the
        /// last value into the hole.
        fn Set(comptime T: type) type {
            return struct {
                ids: std.ArrayList(Id) = .empty,
                values: std.ArrayList(T) = .empty,
                /// By entity index: one past where its value is, 0 for none.
                slots: std.ArrayList(u32) = .empty,

                fn deinit(set: *@This(), allocator: std.mem.Allocator) void {
                    set.ids.deinit(allocator);
                    set.values.deinit(allocator);
                    set.slots.deinit(allocator);
                }

                fn find(set: *const @This(), id: Id) ?usize {
                    if (id.index >= set.slots.items.len) return null;
                    const slot = set.slots.items[id.index];
                    if (slot == 0 or !set.ids.items[slot - 1].eql(id)) return null;
                    return slot - 1;
                }

                fn get(set: *@This(), id: Id) ?*T {
                    return &set.values.items[set.find(id) orelse return null];
                }

                /// `id` given `value`; `id` names a live entity, which `isLive` checked.
                fn put(set: *@This(), allocator: std.mem.Allocator, id: Id, value: T) std.mem.Allocator.Error!void {
                    if (set.find(id)) |index| {
                        set.values.items[index] = value;
                        return;
                    }
                    if (id.index >= set.slots.items.len) try set.slots.appendNTimes(allocator, 0, id.index + 1 - set.slots.items.len);
                    try set.ids.ensureUnusedCapacity(allocator, 1);
                    try set.values.ensureUnusedCapacity(allocator, 1);
                    set.ids.appendAssumeCapacity(id);
                    set.values.appendAssumeCapacity(value);
                    set.slots.items[id.index] = @intCast(set.ids.items.len);
                }

                fn remove(set: *@This(), id: Id) bool {
                    const index = set.find(id) orelse return false;
                    set.slots.items[id.index] = 0;
                    _ = set.ids.swapRemove(index);
                    _ = set.values.swapRemove(index);
                    if (index < set.ids.items.len) set.slots.items[set.ids.items[index].index] = @intCast(index + 1);
                    return true;
                }
            };
        }
    };
}

const utils = @import("utils");
const asset = @import("asset");

const TestId = utils.SlotHandle(.test_entity);
const TestComponents = struct {
    node: Node,
    health: Health,
    mob: Mob,

    const Node = struct { kind: enum { tree, rock } = .tree, charges: u8 = 3 };
    const Health = struct { current: u16 = 10, max: u16 = 10 };
    const Mob = struct { level: u8 = 1, home: ?asset.EntityUuid = null };
};
const TestSets = GameSets(TestId, TestComponents);

fn testId(index: u32, generation: u32) TestId {
    return .{ .index = index, .generation = generation };
}

/// `ids` spawned with no game components, so they are live.
fn spawnBare(sets: *TestSets, ids: []const TestId) !void {
    const none: GameComponents = .{};
    for (ids) |id| try sets.spawn(id, &none, "bare");
}

test "an entity's game components are read typed: a field the file lacks takes its default, one the game lacks is skipped" {
    var sets: TestSets = .init(std.testing.allocator);
    defer sets.deinit();
    var authored: GameComponents = .{};
    try authored.put("node", "{\"kind\":\"rock\"}");
    try authored.put("wings", "{\"span\":2}");
    try authored.put("health", "{\"current\":4,\"max\":12}");
    try authored.put("mob", "{\"home\":\"6f1c2d3e-4b5a-4c6d-8e7f-9a0b1c2d3e4f\"}");
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    try sets.spawn(testId(0, 0), &authored, "tree");
    try std.testing.expectEqual(TestComponents.Node{ .kind = .rock, .charges = 3 }, sets.get(testId(0, 0), .node).?.*);
    try std.testing.expectEqual(TestComponents.Health{ .current = 4, .max = 12 }, sets.get(testId(0, 0), .health).?.*);
    // An entity named by its uuid, as the file names it.
    try std.testing.expect(sets.get(testId(0, 0), .mob).?.home.?.eql(try asset.EntityUuid.parse("6f1c2d3e-4b5a-4c6d-8e7f-9a0b1c2d3e4f")));
    try std.testing.expectEqual(@as(usize, 1), sets.count(.health));
}

test "a value its type refuses fails the entity's read, keeping nothing of it" {
    var sets: TestSets = .init(std.testing.allocator);
    defer sets.deinit();
    var authored: GameComponents = .{};
    try authored.put("health", "{\"current\":3}");
    try authored.put("node", "{\"charges\":300}");
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    try std.testing.expectError(error.Overflow, sets.spawn(testId(0, 0), &authored, "tree"));
    try std.testing.expect(!sets.has(testId(0, 0), .health));
    // Nor is it live: nothing is given to it.
    try std.testing.expectError(error.EntityHandleStale, sets.put(testId(0, 0), .health, .{}));
}

test "a removed entity's values go, a stale id finds nothing and is given nothing, and the packed values stay whole" {
    var sets: TestSets = .init(std.testing.allocator);
    defer sets.deinit();
    const a = testId(0, 0);
    const b = testId(1, 0);
    const c = testId(5, 0);
    try spawnBare(&sets, &.{ a, b, c });
    try sets.put(a, .health, .{ .current = 1 });
    try sets.put(b, .health, .{ .current = 2 });
    try sets.put(c, .health, .{ .current = 3 });
    try sets.put(b, .health, .{ .current = 20 });
    try std.testing.expectEqual(@as(usize, 3), sets.count(.health));

    sets.removeEntity(a);
    try std.testing.expect(!sets.has(a, .health));
    try std.testing.expectError(error.EntityHandleStale, sets.put(a, .health, .{}));
    // What was moved into the hole is still found.
    try std.testing.expectEqual(@as(u16, 3), sets.get(c, .health).?.current);
    try std.testing.expectEqual(@as(u16, 20), sets.get(b, .health).?.current);
    // The slot's next entity is not the old one, nor the old one it.
    const a2 = testId(0, 1);
    try spawnBare(&sets, &.{a2});
    try std.testing.expect(sets.get(a2, .health) == null);
    try sets.put(a2, .health, .{ .current = 7 });
    try std.testing.expect(sets.get(a, .health) == null);
    try std.testing.expect(!sets.remove(a, .health));
    try std.testing.expect(sets.remove(a2, .health));
    try std.testing.expectEqual(@as(usize, 2), sets.count(.health));
    const every = sets.all(.health);
    try std.testing.expectEqual(@as(usize, 2), every.ids.len);
    for (every.ids, every.values) |id, value| try std.testing.expectEqual(sets.get(id, .health).?.current, value.current);
}

test "a query yields every entity having all it names, with each value, and no other" {
    var sets: TestSets = .init(std.testing.allocator);
    defer sets.deinit();
    try spawnBare(&sets, &.{ testId(0, 0), testId(1, 0), testId(2, 0), testId(3, 0) });
    try sets.put(testId(0, 0), .mob, .{ .level = 1 });
    try sets.put(testId(1, 0), .mob, .{ .level = 2 });
    try sets.put(testId(2, 0), .mob, .{ .level = 3 });
    try sets.put(testId(2, 0), .health, .{ .current = 9 });
    try sets.put(testId(0, 0), .health, .{ .current = 5 });
    try sets.put(testId(3, 0), .health, .{ .current = 1 });
    var it = sets.query(&.{ .mob, .health });
    var seen: u32 = 0;
    while (it.next()) |e| {
        switch (e.id.index) {
            0 => try std.testing.expectEqual(@as(u16, 5), e.health.current),
            2 => try std.testing.expectEqual(@as(u16, 9), e.health.current),
            else => return error.TestUnexpectedEntity,
        }
        e.health.current += 1;
        seen += 1;
    }
    try std.testing.expectEqual(@as(u32, 2), seen);
    try std.testing.expectEqual(@as(u16, 6), sets.get(testId(0, 0), .health).?.current);
}

test "a game declaring none reads nothing, and says what it skipped" {
    var sets: GameSets(TestId, struct {}) = .init(std.testing.allocator);
    defer sets.deinit();
    var authored: GameComponents = .{};
    try authored.put("health", "{}");
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    try sets.spawn(testId(0, 0), &authored, "tree");
}

test "every allocation failing in turn while reading leaves nothing behind" {
    var authored: GameComponents = .{};
    try authored.put("node", "{\"kind\":\"rock\",\"charges\":1}");
    try authored.put("health", "{\"current\":4,\"max\":12}");
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn read(allocator: std.mem.Allocator, from: *const GameComponents) !void {
            var sets: TestSets = .init(allocator);
            defer sets.deinit();
            sets.spawn(testId(0, 0), from, "tree") catch |err| {
                try std.testing.expect(!sets.has(testId(0, 0), .node));
                return err;
            };
        }
    }.read, .{&authored});
}
