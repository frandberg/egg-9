//! A scene's collections as the editor edits them: named, ordered lists of its entities, read from and
//! written to the scene's collections file (`asset.Collections`) beside it, and kept in step with the
//! scene — an entity deleted leaves every list, a duplicate joins its original's (`editor/CLAUDE.md`,
//! collections). Not the scene's: the runtime never asks what collection an entity is in, so neither
//! the scene file nor `engine.scene2d.Scene2D` holds them.
//!
//! A value the history snapshots and diffs as it does the scene's settings (`History`): `clone` and
//! `eql`.

const std = @import("std");
const engine = @import("egg-9");
const asset = @import("asset");
const utils = @import("utils");

const EntityUuid = engine.asset.EntityUuid;
const Scene2D = engine.scene2d.Scene2D;

const RegistryIndex = @import("../assets/RegistryIndex.zig");
const registering = @import("../assets/registering.zig");
const Status = @import("../ui/Status.zig");

const log = std.log.scoped(.editor);

const Collections = @This();

/// A collection's name: a Zig identifier, what the generated array is called.
pub const Name = utils.BoundedString(64);

pub const Collection = struct {
    name: Name,
    /// Its entities, in order, each once.
    members: std.ArrayList(EntityUuid) = .empty,
};

allocator: std.mem.Allocator,
list: std.ArrayList(Collection) = .empty,

/// What a name is refused for: no Zig identifier, or another collection's.
pub const NameError = error{ CollectionNameInvalid, CollectionNameTaken };

pub fn init(allocator: std.mem.Allocator) Collections {
    return .{ .allocator = allocator };
}

pub fn deinit(self: *Collections) void {
    for (self.list.items) |*collection| collection.members.deinit(self.allocator);
    self.list.deinit(self.allocator);
}

/// A copy owning its own lists, in `allocator`.
pub fn clone(self: *const Collections, allocator: std.mem.Allocator) std.mem.Allocator.Error!Collections {
    var copy: Collections = .init(allocator);
    errdefer copy.deinit();
    try copy.list.ensureTotalCapacity(allocator, self.list.items.len);
    for (self.list.items) |collection| {
        var members = try collection.members.clone(allocator);
        errdefer members.deinit(allocator);
        copy.list.appendAssumeCapacity(.{ .name = collection.name, .members = members });
    }
    return copy;
}

/// Whether `a` and `b` hold the same collections, named alike, their members in the same order.
pub fn eql(a: *const Collections, b: *const Collections) bool {
    if (a.list.items.len != b.list.items.len) return false;
    for (a.list.items, b.list.items) |left, right| {
        if (!std.mem.eql(u8, left.name.text(), right.name.text())) return false;
        if (left.members.items.len != right.members.items.len) return false;
        for (left.members.items, right.members.items) |one, other| if (!one.eql(other)) return false;
    }
    return true;
}

/// The collections of `scene`, the `Scene` at `scene_path`, read from the file its registry entry names:
/// none for a scene with no such file or not registered, and none, with a warning, for a file that
/// cannot be read. What the file holds that the scene lacks is dropped, with a warning, so the next save
/// writes lists the build accepts.
pub fn load(allocator: std.mem.Allocator, io: std.Io, registry_index: *const RegistryIndex, scene_path: []const u8, comptime Scene: type, scene: *const Scene) std.mem.Allocator.Error!Collections {
    const entry = (try registry_index.findBySource(RegistryIndex.Scene, allocator, registry_index.scenes, scene_path)) orelse return .init(allocator);
    const relative = entry.collections orelse return .init(allocator);
    const path = try registry_index.makeSourcePath(allocator, relative);
    defer allocator.free(path);
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(asset.max_source_bytes)) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            log.warn("{s}: cannot read the scene's collections ({t}); it has none until they are saved", .{ path, err });
            return .init(allocator);
        },
    };
    defer allocator.free(bytes);
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const file = asset.Collections.parse(arena.allocator(), bytes) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            log.warn("{s}: {t}; the scene has no collections until they are saved", .{ path, err });
            return .init(allocator);
        },
    };
    var collections = try fromFile(allocator, file);
    const dropped = collections.dropMissing(Scene, scene);
    if (dropped > 0) log.warn("{s}: {d} listed entities are not in the scene, and are dropped", .{ path, dropped });
    return collections;
}

/// These collections to the file of the scene at `scene_path` — beside it, `<stem>.collections.json`, the
/// first time, recorded in its registry entry at `registry_path`. Nothing to write for a scene with none
/// and no file. Whether the save may go on; the reason in `status` when not.
pub fn save(self: *const Collections, io: std.Io, status: *Status, registry_index: *const RegistryIndex, registry_path: []const u8, scene_path: []const u8) std.mem.Allocator.Error!bool {
    const entry = (try registry_index.findBySource(RegistryIndex.Scene, self.allocator, registry_index.scenes, scene_path)) orelse {
        if (self.list.items.len > 0) status.set("the scene is not registered, so its collections are not saved", .{});
        return self.list.items.len == 0;
    };
    if (entry.collections == null and self.list.items.len == 0) return true;
    var relative_buffer: [512]u8 = undefined;
    const relative = entry.collections orelse findPath(&relative_buffer, entry.source_path) orelse {
        status.set("save failed: the collections' file name for {s} is too long", .{entry.source_path});
        return false;
    };
    const path = try registry_index.makeSourcePath(self.allocator, relative);
    defer self.allocator.free(path);
    var out: std.Io.Writer.Allocating = .init(self.allocator);
    defer out.deinit();
    // Written into memory: a write that fails is out of memory.
    self.write(&out.writer) catch return error.OutOfMemory;
    utils.file.writeAtomically(io, path, out.written()) catch |err| {
        status.set("save failed: {s}: {t}", .{ relative, err });
        return false;
    };
    if (entry.collections == null) {
        return registering.setSceneCollections(self.allocator, io, status, registry_path, entry.name, relative);
    }
    return true;
}

/// Where a scene's collections file goes, beside it: `scenes/level.json` → `scenes/level.collections.json`.
fn findPath(buffer: []u8, scene_source: []const u8) ?[]const u8 {
    const stem = if (std.mem.endsWith(u8, scene_source, ".json")) scene_source[0 .. scene_source.len - ".json".len] else scene_source;
    return std.fmt.bufPrint(buffer, "{s}.collections.json", .{stem}) catch null;
}

/// The collections a file holds, as `asset.Collections.parse` reads them. What the editor cannot keep
/// — a name that is no identifier or is taken, an entity that is no uuid or is listed twice — is
/// dropped with a warning naming it, so the next save writes a file the build accepts.
pub fn fromFile(allocator: std.mem.Allocator, file: asset.Collections) std.mem.Allocator.Error!Collections {
    var collections: Collections = .init(allocator);
    errdefer collections.deinit();
    for (file.collections) |collection| {
        const name = Name.fromText(collection.name) catch {
            log.warn("collection '{s}': its name is too long to keep; it is dropped", .{collection.name});
            continue;
        };
        if (!isNameValid(name.text()) or collections.find(name.text()) != null) {
            log.warn("collection '{s}': its name is no identifier or is taken; it is dropped", .{collection.name});
            continue;
        }
        try collections.list.append(allocator, .{ .name = name });
        const members = &collections.list.items[collections.list.items.len - 1].members;
        for (collection.entities) |text| {
            const uuid = EntityUuid.parse(text) catch {
                log.warn("collection '{s}': '{s}' is no entity's uuid; it is dropped", .{ collection.name, text });
                continue;
            };
            if (contains(members.items, uuid)) continue;
            try members.append(allocator, uuid);
        }
    }
    return collections;
}

/// The file `asset.Collections.write` writes, in the order the collections and their members are.
pub fn write(self: *const Collections, writer: *std.Io.Writer) (std.mem.Allocator.Error || std.Io.Writer.Error)!void {
    var arena: std.heap.ArenaAllocator = .init(self.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const file = try allocator.alloc(asset.Collections.Collection, self.list.items.len);
    for (self.list.items, file) |collection, *written| {
        const entities = try allocator.alloc([]const u8, collection.members.items.len);
        for (collection.members.items, entities) |uuid, *text| {
            const buffer = try allocator.alloc(u8, 36);
            text.* = uuid.toString(buffer[0..36]);
        }
        written.* = .{ .name = collection.name.text(), .entities = entities };
    }
    try (asset.Collections{ .collections = file }).write(writer);
}

/// Every member `scene` does not have taken out of its lists — a scene changed outside the editor.
/// How many were.
pub fn dropMissing(self: *Collections, comptime Scene: type, scene: *const Scene) usize {
    var dropped: usize = 0;
    for (self.list.items) |*collection| {
        var index: usize = 0;
        while (index < collection.members.items.len) {
            if (scene.contains(collection.members.items[index])) {
                index += 1;
            } else {
                _ = collection.members.orderedRemove(index);
                dropped += 1;
            }
        }
    }
    return dropped;
}

/// `uuids` taken out of every collection: what deleting them does.
pub fn removeEntities(self: *Collections, uuids: []const EntityUuid) void {
    for (self.list.items) |*collection| {
        var index: usize = 0;
        while (index < collection.members.items.len) {
            if (contains(uuids, collection.members.items[index])) {
                _ = collection.members.orderedRemove(index);
            } else index += 1;
        }
    }
}

/// Each of `copies` put into every collection its original — `originals`, one for one — is in, right
/// after it: a duplicate joins what its original is in.
pub fn joinCopies(self: *Collections, originals: []const EntityUuid, copies: []const EntityUuid) std.mem.Allocator.Error!void {
    for (self.list.items) |*collection| {
        var index: usize = 0;
        while (index < collection.members.items.len) : (index += 1) {
            const member = collection.members.items[index];
            for (originals, copies) |original, copy| {
                if (!original.eql(member)) continue;
                try collection.members.insert(self.allocator, index + 1, copy);
                index += 1;
                break;
            }
        }
    }
}

/// The index of the collection named `name`, if there is one.
pub fn find(self: *const Collections, name: []const u8) ?usize {
    for (self.list.items, 0..) |collection, index| {
        if (std.mem.eql(u8, collection.name.text(), name)) return index;
    }
    return null;
}

/// A new, empty collection named `name`, last. `error.CollectionNameInvalid` for a name that is no
/// identifier — what the generated array would be called — or too long, `error.CollectionNameTaken`
/// for one another collection has.
pub fn add(self: *Collections, name: []const u8) (std.mem.Allocator.Error || NameError)!usize {
    const checked = try checkName(self, name, null);
    try self.list.append(self.allocator, .{ .name = checked });
    return self.list.items.len - 1;
}

/// Collection `index` named `name`, by `add`'s rules; its own name is no conflict.
pub fn rename(self: *Collections, index: usize, name: []const u8) NameError!void {
    self.list.items[index].name = try checkName(self, name, index);
}

/// Collection `index` gone; its entities stay in the scene.
pub fn remove(self: *Collections, index: usize) void {
    var collection = self.list.orderedRemove(index);
    collection.members.deinit(self.allocator);
}

/// `uuid` last in collection `index`, unless it is in it already.
pub fn addMember(self: *Collections, index: usize, uuid: EntityUuid) std.mem.Allocator.Error!void {
    const members = &self.list.items[index].members;
    if (contains(members.items, uuid)) return;
    try members.append(self.allocator, uuid);
}

/// `uuid` out of collection `index`, if it is in it.
pub fn removeMember(self: *Collections, index: usize, uuid: EntityUuid) void {
    const members = &self.list.items[index].members;
    for (members.items, 0..) |member, at| if (member.eql(uuid)) {
        _ = members.orderedRemove(at);
        return;
    };
}

/// Collection `index`'s member at `from` moved to `to`, the others keeping their order.
pub fn moveMember(self: *Collections, index: usize, from: usize, to: usize) std.mem.Allocator.Error!void {
    const members = &self.list.items[index].members;
    const moved = members.orderedRemove(from);
    try members.insert(self.allocator, to, moved);
}

/// Whether collection `index` has `uuid`.
pub fn has(self: *const Collections, index: usize, uuid: EntityUuid) bool {
    return contains(self.list.items[index].members.items, uuid);
}

/// Whether `name` can name a collection: an identifier, as the generated array is named by it.
pub fn isNameValid(name: []const u8) bool {
    return std.zig.isValidId(name);
}

fn checkName(self: *const Collections, name: []const u8, own: ?usize) !Name {
    if (!isNameValid(name)) return error.CollectionNameInvalid;
    const checked = Name.fromText(name) catch return error.CollectionNameInvalid;
    if (self.find(name)) |found| if (own == null or found != own.?) return error.CollectionNameTaken;
    return checked;
}

fn contains(uuids: []const EntityUuid, uuid: EntityUuid) bool {
    for (uuids) |member| if (member.eql(uuid)) return true;
    return false;
}

fn testUuid(n: u8) EntityUuid {
    return EntityUuid.fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "a deleted entity leaves every collection, and a duplicate joins its original's, right after it" {
    var collections: Collections = .init(std.testing.allocator);
    defer collections.deinit();
    const coins = try collections.add("coins");
    const pickups = try collections.add("pickups");
    for ([_]u8{ 1, 2, 3 }) |n| try collections.addMember(coins, testUuid(n));
    try collections.addMember(pickups, testUuid(2));

    try collections.joinCopies(&.{ testUuid(2), testUuid(9) }, &.{ testUuid(20), testUuid(90) });
    try std.testing.expectEqualSlices(EntityUuid, &.{ testUuid(1), testUuid(2), testUuid(20), testUuid(3) }, collections.list.items[coins].members.items);
    try std.testing.expectEqualSlices(EntityUuid, &.{ testUuid(2), testUuid(20) }, collections.list.items[pickups].members.items);

    collections.removeEntities(&.{ testUuid(2), testUuid(3) });
    try std.testing.expectEqualSlices(EntityUuid, &.{ testUuid(1), testUuid(20) }, collections.list.items[coins].members.items);
    try std.testing.expectEqualSlices(EntityUuid, &.{testUuid(20)}, collections.list.items[pickups].members.items);
}

test "a name must be an identifier and one collection's" {
    var collections: Collections = .init(std.testing.allocator);
    defer collections.deinit();
    _ = try collections.add("coins");
    try std.testing.expectError(error.CollectionNameTaken, collections.add("coins"));
    try std.testing.expectError(error.CollectionNameInvalid, collections.add("two words"));
    try std.testing.expectError(error.CollectionNameInvalid, collections.add(""));
    const other = try collections.add("gems");
    try std.testing.expectError(error.CollectionNameTaken, collections.rename(other, "coins"));
    try collections.rename(other, "gems");
}

test "collections written and read back are equal, and a copy is equal until it changes" {
    var collections: Collections = .init(std.testing.allocator);
    defer collections.deinit();
    const coins = try collections.add("coins");
    try collections.addMember(coins, testUuid(2));
    try collections.addMember(coins, testUuid(1));
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try collections.write(&out.writer);

    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var read = try fromFile(std.testing.allocator, try asset.Collections.parse(arena.allocator(), out.written()));
    defer read.deinit();
    try std.testing.expect(collections.eql(&read));

    var copy = try collections.clone(std.testing.allocator);
    defer copy.deinit();
    try std.testing.expect(collections.eql(&copy));
    try copy.moveMember(0, 1, 0);
    try std.testing.expect(!collections.eql(&copy));
}

test "what a file holds that the editor cannot keep is dropped, and the rest kept" {
    // Each thing dropped is a warning.
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var read = try fromFile(std.testing.allocator, .{ .collections = &.{
        .{ .name = "coins", .entities = &.{ "00000000-0000-4000-8000-000000000001", "not-a-uuid", "00000000-0000-4000-8000-000000000001" } },
        .{ .name = "coins", .entities = &.{} },
        .{ .name = "two words", .entities = &.{} },
    } });
    defer read.deinit();
    try std.testing.expectEqual(@as(usize, 1), read.list.items.len);
    try std.testing.expectEqualSlices(EntityUuid, &.{testUuid(1)}, read.list.items[0].members.items);
}

test "a 3D scene's collections drop what it no longer has" {
    const Scene3D = engine.scene3d.Scene3D;
    var scene = Scene3D.init(std.testing.allocator);
    defer scene.deinit();
    const kept: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000001);
    const gone: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000002);
    try scene.put(kept, .{});
    var collections: Collections = .init(std.testing.allocator);
    defer collections.deinit();
    const orbs = try collections.add("orbs");
    try collections.addMember(orbs, kept);
    try collections.addMember(orbs, gone);
    try std.testing.expectEqual(@as(usize, 1), collections.dropMissing(Scene3D, &scene));
    try std.testing.expectEqualSlices(EntityUuid, &.{kept}, collections.list.items[orbs].members.items);
}
