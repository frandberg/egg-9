//! What the Inspector shows of an entity's own game components — a 2D entity's `game` component
//! (`engine.scene.GameComponents`): a header for each one every selected entity has, its fields drawn
//! from the game library's description of its types (`asset.game_components`) and written back as the
//! JSON the game reads, or, with no library built, its JSON as text; and "Add component"'s entries for
//! the game's components some selected entity lacks. An edit is made to the field it changed in each
//! selected entity's own JSON, so it carries as an engine component's edit does, leaf by leaf.

const std = @import("std");
const engine = @import("egg-9");
const asset = @import("asset");
const utils = @import("utils");
const imgui = @import("imgui_integration");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const icons = @import("../ui/icons.zig");
const theme = @import("../ui/theme.zig");

const ig = imgui.ig;
const described = asset.game_components;
const GameComponents = engine.scene.GameComponents;
const EntityUuid = engine.asset.EntityUuid;

/// What adding a game component to an entity can fail with: its override entry not made, its `game`
/// component not added, or more than one entity's game components hold.
pub const AddError = engine.scene.storage.PutError || engine.scene.storage.AddError || GameComponents.Error;

/// A field's place in its game component: the names from the component's value down to it.
pub const Path = utils.BoundedArray([]const u8, max_depth);
const max_depth = 8;

/// One field edited this frame: where, and what it is now. Written into every selected entity's own
/// value of the component, so the others keep what they had elsewhere.
pub const Edit = struct { path: Path, value: std.json.Value };

/// A header for each game component every selected entity has of its own, showing the primary's — its
/// fields by `description` when the game describes it, else its JSON. Closing a header removes it from
/// every selected entity.
pub fn show(comptime Document: type, document: *Document, primary: EntityUuid, description: ?[]const described.Component, registry_index: *const RegistryIndex) void {
    const own = findOwnGame(Document, document, primary) orelse return;
    // Drawn from a copy: an edit rewrites the text the members are read from.
    const before = own.*;
    var members = before.iterator();
    var shown: usize = 0;
    while (members.next()) |member| {
        if (findCoverage(Document, document, member.name) != .all) continue;
        shown += 1;
        var id: [64:0]u8 = undefined;
        ig.pushID(imgui.c_string.terminate(&id, member.name));
        defer ig.popID();
        var keep = true;
        var heading: [96:0]u8 = undefined;
        if (ig.collapsingHeaderBoolPtr(writeTitle(&heading, member.name), &keep, .{ .default_open = true })) {
            const component = if (description) |components| described.findComponent(components, member.name) else null;
            if (description != null and component == null) {
                ig.textColored(theme.error_text, "Not one of the game's components: the game skips it.");
            }
            if (imgui.inspector.beginTable()) {
                defer ig.endTable();
                var scratch: [32 * GameComponents.capacity]u8 = undefined;
                var fixed: std.heap.FixedBufferAllocator = .init(&scratch);
                const edit = if (component) |known|
                    editComponent(Document, .{ .allocator = fixed.allocator(), .registry_index = registry_index, .document = document }, known.value, member.json)
                else
                    editRaw(fixed.allocator(), member.json);
                if (edit) |made| writeToSelection(Document, document, fixed.allocator(), member.name, made) catch |err| {
                    document.status.set("cannot edit {s}: {t}", .{ member.name, err });
                };
            }
        }
        if (!keep) removeFromSelection(Document, document, member.name);
    }
    if (shown > 0 and description == null) ig.textDisabled("Build the game to edit its components by their fields.");
}

/// "Add component"'s entries for the game's own components, inside its combo: each the game describes
/// that some selected entity lacks, matching `filter`. Adding gives each entity that lacks it the value
/// its prefabs give, else the description's default.
pub fn listAddable(comptime Document: type, document: *Document, description: ?[]const described.Component, filter: []const u8) void {
    const components = description orelse {
        ig.textDisabled("The game's own components are listed once it is built.");
        return;
    };
    for (components) |*component| {
        if (findCoverage(Document, document, component.name) == .all) continue;
        var heading: [96:0]u8 = undefined;
        const label = writeTitle(&heading, component.name);
        if (filter.len != 0 and std.ascii.findIgnoreCase(label, filter) == null) continue;
        if (ig.selectable(label)) addToSelection(Document, document, component) catch |err| {
            document.status.set("cannot add {s}: {t}", .{ component.name, err });
        };
    }
}

/// How many of the game components some selected entity has of its own the rest lack: what the
/// Inspector counts among those not shown.
pub fn countPartial(comptime Document: type, document: *Document) usize {
    var partial: usize = 0;
    var seen: std.StringArrayHashMapUnmanaged(void) = .empty;
    var scratch: [4096]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&scratch);
    for (document.selection.uuids()) |uuid| {
        const own = findOwnGame(Document, document, uuid) orelse continue;
        var members = own.iterator();
        while (members.next()) |member| {
            const entry = seen.getOrPut(fixed.allocator(), member.name) catch return partial;
            if (entry.found_existing) continue;
            if (findCoverage(Document, document, member.name) == .some) partial += 1;
        }
    }
    return partial;
}

/// `component` added to every selected entity that lacks it of its own — to an instance's entity's
/// override entry, made if need be — with the value its prefabs give it, else `component`'s default.
pub fn addToSelection(comptime Document: type, document: *Document, component: *const described.Component) AddError!void {
    var default: [GameComponents.capacity]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&default);
    var jws: std.json.Stringify = .{ .writer = &writer };
    described.writeDefault(component.value, &jws) catch return error.CapacityExceeded;
    for (document.selection.uuids()) |uuid| {
        const own = try document.ensureOwn(uuid);
        if (!document.scene.has(own, .game)) try document.scene.add(own, .game, .{});
        const game = document.scene.get(own, .game).?;
        if (game.find(component.name) != null) continue;
        const given = if (document.drawn().constGet(uuid, .game)) |drawn| drawn.find(component.name) else null;
        try game.put(component.name, given orelse writer.buffered());
    }
}

/// The game component `name` removed from every selected entity's own, and its `game` component with
/// it once that holds none: a file keeps no empty one.
pub fn removeFromSelection(comptime Document: type, document: *Document, name: []const u8) void {
    for (document.selection.uuids()) |uuid| {
        const own = findOwnGame(Document, document, uuid) orelse continue;
        _ = own.remove(name);
        if (own.count() == 0) document.removeOwn(uuid, .game);
    }
}

/// `edit` made to the game component `name` of every selected entity that has it of its own: the
/// field it names set in each one's JSON, the rest of each kept.
pub fn writeToSelection(comptime Document: type, document: *Document, allocator: std.mem.Allocator, name: []const u8, edit: Edit) (std.mem.Allocator.Error || GameComponents.Error)!void {
    for (document.selection.uuids()) |uuid| {
        const own = findOwnGame(Document, document, uuid) orelse continue;
        const json = own.find(name) orelse continue;
        var out: [GameComponents.capacity]u8 = undefined;
        try own.put(name, try writeAt(allocator, json, edit.path.constSlice(), edit.value, &out));
    }
}

/// `json` with the value at `path` made `value`, written compact into `out`: the objects on the way made
/// where `json` lacks them, everything else as it was.
pub fn writeAt(allocator: std.mem.Allocator, json: []const u8, path: []const []const u8, value: std.json.Value, out: *[GameComponents.capacity]u8) (std.mem.Allocator.Error || GameComponents.Error)![]const u8 {
    var root = std.json.parseFromSliceLeaky(std.json.Value, allocator, json, .{ .parse_numbers = false }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // What a game component holds is JSON: the component checked it when it was put.
        else => unreachable,
    };
    var at = &root;
    for (path) |name| {
        if (at.* != .object) at.* = .{ .object = .empty };
        const entry = try at.object.getOrPut(allocator, name);
        if (!entry.found_existing) entry.value_ptr.* = .null;
        at = entry.value_ptr;
    }
    at.* = value;
    var writer: std.Io.Writer = .fixed(out);
    std.json.Stringify.value(root, .{}, &writer) catch return error.CapacityExceeded;
    return writer.buffered();
}

/// `uuid`'s own `game` component, an instance's entity's in its override entry; `null` without one.
fn findOwnGame(comptime Document: type, document: *Document, uuid: EntityUuid) ?*GameComponents {
    return document.scene.get(document.findOwn(uuid) orelse return null, .game);
}

/// Whether every selected entity has the game component `name` of its own, some do, or none.
fn findCoverage(comptime Document: type, document: *Document, name: []const u8) enum { all, some, none } {
    var with: usize = 0;
    for (document.selection.uuids()) |uuid| {
        const own = findOwnGame(Document, document, uuid) orelse continue;
        if (own.find(name) != null) with += 1;
    }
    if (with == 0) return .none;
    return if (with == document.selection.count()) .all else .some;
}

/// `name` as a header: the first letter capitalized and underscores as spaces, as an engine component's
/// title is (`imgui.inspector.title`), after the glyph every game component has.
fn writeTitle(buffer: *[96:0]u8, name: []const u8) [:0]const u8 {
    const glyph = icons.entity ++ "  ";
    const room = @min(name.len, buffer.len - glyph.len);
    @memcpy(buffer[0..glyph.len], glyph);
    for (buffer[glyph.len..][0..room], name[0..room], 0..) |*out, char, index| {
        out.* = if (char == '_') ' ' else if (index == 0) std.ascii.toUpper(char) else char;
    }
    buffer[glyph.len + room] = 0;
    return buffer[0 .. glyph.len + room :0];
}

/// What drawing a described value needs: an allocator for this frame's values, and what the asset and
/// entity pickers list.
fn Context(comptime Document: type) type {
    return struct {
        allocator: std.mem.Allocator,
        registry_index: *const RegistryIndex,
        document: *Document,
    };
}

/// The component `json` holds as the rows of its description `value`, the first field edited, if any.
fn editComponent(comptime Document: type, context: Context(Document), value: described.Value, json: []const u8) ?Edit {
    const current = std.json.parseFromSliceLeaky(std.json.Value, context.allocator, json, .{ .parse_numbers = false }) catch return null;
    var path: Path = .{};
    switch (value) {
        .@"struct" => |fields| return editFields(Document, context, fields, current, &path),
        else => return editValue(Document, context, "Value", value, current, &path),
    }
}

/// A component the game does not describe, or none is, as its JSON: replaced whole when edited.
fn editRaw(allocator: std.mem.Allocator, json: []const u8) ?Edit {
    var out: [GameComponents.capacity]u8 = undefined;
    const edited = imgui.inspector.editJson("JSON", json, &out) orelse return null;
    const value = std.json.parseFromSliceLeaky(std.json.Value, allocator, edited, .{ .parse_numbers = false }) catch return null;
    return .{ .path = .{}, .value = value };
}

/// The fields of a struct as rows, each read from `current`'s member of its name or, missing, its
/// default.
fn editFields(comptime Document: type, context: Context(Document), fields: []const described.Field, current: std.json.Value, path: *Path) ?Edit {
    var edit: ?Edit = null;
    for (fields) |field| {
        const member = if (current == .object) current.object.get(field.name) else null;
        var label: [64:0]u8 = undefined;
        ig.pushID(imgui.c_string.terminate(&label, field.name));
        defer ig.popID();
        var titled: [96:0]u8 = undefined;
        const shown = writeFieldTitle(&titled, field.name);
        if (path.len == max_depth) continue;
        path.append(field.name) catch unreachable;
        defer _ = path.pop();
        if (editValue(Document, context, shown, field.value, member, path)) |made| edit = edit orelse made;
    }
    return edit;
}

fn writeFieldTitle(buffer: *[96:0]u8, name: []const u8) [:0]const u8 {
    const room = @min(name.len, buffer.len);
    for (buffer[0..room], name[0..room], 0..) |*out, char, index| {
        out.* = if (char == '_') ' ' else if (index == 0) std.ascii.toUpper(char) else char;
    }
    buffer[room] = 0;
    return buffer[0..room :0];
}

/// One value as the widget its kind is edited with, in the row `label`: `current` as the file holds it,
/// or its default when the file leaves it out. What changed, at `path`, if anything did.
fn editValue(comptime Document: type, context: Context(Document), label: [:0]const u8, value: described.Value, current: ?std.json.Value, path: *Path) ?Edit {
    const allocator = context.allocator;
    switch (value) {
        .bool => |default| {
            var on = if (current) |json| (if (json == .bool) json.bool else default) else default;
            if (!imgui.inspector.edit(bool, label, &on)) return null;
            return .{ .path = path.*, .value = .{ .bool = on } };
        },
        .int => |int| {
            const low: i64 = @intCast(std.math.clamp(int.min, std.math.minInt(i64), std.math.maxInt(i64)));
            const high: i64 = @intCast(std.math.clamp(int.max, std.math.minInt(i64), std.math.maxInt(i64)));
            var number: i64 = readInt(current) orelse @intCast(std.math.clamp(int.default, low, high));
            if (!imgui.inspector.edit(i64, label, &number)) return null;
            number = std.math.clamp(number, low, high);
            return .{ .path = path.*, .value = writeNumber(allocator, "{d}", .{number}) orelse return null };
        },
        .float => |default| {
            var number: f32 = readFloat(current) orelse @floatCast(default);
            if (!imgui.inspector.edit(f32, label, &number)) return null;
            return .{ .path = path.*, .value = writeNumber(allocator, "{d}", .{number}) orelse return null };
        },
        .@"enum" => |choice| {
            imgui.inspector.row(label);
            const chosen = if (current) |json| (if (json == .string) findName(choice.names, json.string) else null) else null;
            const index = chosen orelse choice.default;
            var preview: [64:0]u8 = undefined;
            if (!ig.beginCombo("##value", imgui.c_string.terminate(&preview, choice.names[index]), .{})) return null;
            defer ig.endCombo();
            for (choice.names, 0..) |name, candidate| {
                var text: [64:0]u8 = undefined;
                if (ig.selectableEx(imgui.c_string.terminate(&text, name), candidate == index, .{}, .{ .x = 0, .y = 0 }) and candidate != index) {
                    return .{ .path = path.*, .value = .{ .string = name } };
                }
            }
            return null;
        },
        .vector => |vector| switch (vector.len) {
            inline 2, 3, 4 => |len| return editVector(Document, context, len, label, vector.default, current, path),
            else => return editJsonValue(allocator, label, current, path),
        },
        .color => |default| {
            var color: engine.math.Color = .{
                .r = readMemberFloat(current, "r") orelse default[0],
                .g = readMemberFloat(current, "g") orelse default[1],
                .b = readMemberFloat(current, "b") orelse default[2],
                .a = readMemberFloat(current, "a") orelse default[3],
            };
            if (!imgui.inspector.edit(engine.math.Color, label, &color)) return null;
            var object: std.json.ObjectMap = .empty;
            inline for (.{ "r", "g", "b", "a" }) |channel| {
                object.put(allocator, channel, writeNumber(allocator, "{d}", .{@field(color, channel)}) orelse return null) catch return null;
            }
            return .{ .path = path.*, .value = .{ .object = object } };
        },
        .text => |text| {
            imgui.inspector.row(label);
            var buffer: [GameComponents.capacity:0]u8 = undefined;
            const shown = if (current) |json| (if (json == .string) json.string else text.default) else text.default;
            _ = imgui.c_string.terminate(&buffer, shown[0..@min(shown.len, text.capacity)]);
            if (!ig.inputText("##value", &buffer[0], @min(text.capacity, GameComponents.capacity - 1) + 1, .{})) return null;
            const typed = allocator.dupe(u8, std.mem.sliceTo(&buffer, 0)) catch return null;
            return .{ .path = path.*, .value = .{ .string = typed } };
        },
        .asset => |named| {
            const text = if (current) |json| (if (json == .string) json.string else named.default) else named.default;
            const picked = pickAsset(allocator, context.registry_index, label, named.kind, text) orelse return null;
            return .{ .path = path.*, .value = .{ .string = picked } };
        },
        .entity => |default| {
            const text = if (current) |json| (if (json == .string) json.string else default) else default;
            const uuid = EntityUuid.parse(text) catch null;
            imgui.inspector.row(label);
            const picked = pickEntity(Document, context.document, if (uuid) |known| (if (known.value == 0) null else known) else null) orelse return null;
            const chosen: EntityUuid = switch (picked) {
                .none => .{ .value = 0 },
                .entity => |entity| entity,
            };
            const written = std.fmt.allocPrint(allocator, "{f}", .{chosen}) catch return null;
            return .{ .path = path.*, .value = .{ .string = written } };
        },
        .@"struct" => |fields| {
            if (!imgui.inspector.beginGroup(label)) return null;
            defer imgui.inspector.endGroup(label);
            return editFields(Document, context, fields, current orelse .null, path);
        },
        .optional => |optional| {
            const present = if (current) |json| json != .null else optional.present;
            var on = present;
            if (imgui.inspector.edit(bool, label, &on) and on != present) {
                if (!on) return .{ .path = path.*, .value = .null };
                return .{ .path = path.*, .value = readDefault(allocator, optional.child.*) orelse return null };
            }
            if (!present) return null;
            const inner = if (current) |json| (if (json != .null) json else null) else null;
            return editValue(Document, context, "  Value", optional.child.*, inner, path);
        },
        .list, .other => return editJsonValue(allocator, label, current, path),
    }
}

/// A vector of `len` axes, `x`, `y` and `z` and `w` as long as it is: one axis carried alone when one
/// changed, as an engine vector's is.
fn editVector(comptime Document: type, context: Context(Document), comptime len: comptime_int, label: [:0]const u8, default: [4]f32, current: ?std.json.Value, path: *Path) ?Edit {
    const Vector = switch (len) {
        2 => engine.math.Vec2f,
        3 => engine.math.Vec3f,
        4 => engine.math.Vec4f,
        else => comptime unreachable,
    };
    const axes = [_][]const u8{ "x", "y", "z", "w" };
    var vector: Vector = undefined;
    inline for (0..len) |index| @field(vector, axes[index]) = readMemberFloat(current, axes[index]) orelse default[index];
    const before = vector;
    if (!imgui.inspector.edit(Vector, label, &vector)) return null;
    var changed: ?usize = null;
    var count: usize = 0;
    inline for (0..len) |index| if (@field(before, axes[index]) != @field(vector, axes[index])) {
        changed = index;
        count += 1;
    };
    if (count == 1 and path.len < max_depth) {
        const index = changed.?;
        var at = path.*;
        at.append(axes[index]) catch unreachable;
        const axis = inline for (0..len) |known| {
            if (known == index) break @field(vector, axes[known]);
        } else unreachable;
        return .{ .path = at, .value = writeNumber(context.allocator, "{d}", .{axis}) orelse return null };
    }
    var object: std.json.ObjectMap = .empty;
    inline for (0..len) |index| {
        object.put(context.allocator, axes[index], writeNumber(context.allocator, "{d}", .{@field(vector, axes[index])}) orelse return null) catch return null;
    }
    return .{ .path = path.*, .value = .{ .object = object } };
}

/// A value of a shape with no widget of its own, as its JSON.
fn editJsonValue(allocator: std.mem.Allocator, label: [:0]const u8, current: ?std.json.Value, path: *Path) ?Edit {
    var text: [GameComponents.capacity]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&text);
    std.json.Stringify.value(current orelse .null, .{}, &writer) catch return null;
    var out: [GameComponents.capacity]u8 = undefined;
    const edited = imgui.inspector.editJson(label, writer.buffered(), &out) orelse return null;
    const value = std.json.parseFromSliceLeaky(std.json.Value, allocator, edited, .{ .parse_numbers = false }) catch return null;
    return .{ .path = path.*, .value = value };
}

/// The asset of `kind` the uuid `text` names among the registry's, picked from those it lists by name:
/// the uuid of the one chosen, as text in `allocator`, if one was.
fn pickAsset(allocator: std.mem.Allocator, registry_index: *const RegistryIndex, label: [:0]const u8, kind: asset.Kind, text: []const u8) ?[]const u8 {
    return switch (kind) {
        .texture => pickNamed(RegistryIndex.Texture, allocator, registry_index.textures, label, text),
        .atlas => pickNamed(RegistryIndex.Atlas, allocator, registry_index.atlases, label, text),
        .tilemap => pickNamed(RegistryIndex.Tilemap, allocator, registry_index.tilemaps, label, text),
        .scene => pickNamed(RegistryIndex.Scene, allocator, registry_index.scenes, label, text),
        .prefab => pickNamed(RegistryIndex.Prefab, allocator, registry_index.prefabs, label, text),
        .font => pickNamed(RegistryIndex.Font, allocator, registry_index.fonts, label, text),
        .animator => pickNamed(RegistryIndex.Animator, allocator, registry_index.animators, label, text),
        .mesh => pickNamed(RegistryIndex.Mesh, allocator, registry_index.meshes, label, text),
        .collision_mesh => pickNamed(RegistryIndex.CollisionMesh, allocator, registry_index.collision_meshes, label, text),
        .sound => pickNamed(RegistryIndex.Sound, allocator, registry_index.sounds, label, text),
        .rig => pickNamed(RegistryIndex.Rig, allocator, registry_index.rigs, label, text),
        .rig_clip => pickNamed(RegistryIndex.RigClip, allocator, registry_index.rig_clips, label, text),
        // The registry index lists no shaders: one is named by its uuid.
        .shader => {
            imgui.inspector.row(label);
            var shown: [40:0]u8 = undefined;
            ig.textDisabled("%s", imgui.c_string.terminate(&shown, text).ptr);
            return null;
        },
    };
}

fn pickNamed(comptime Entry: type, allocator: std.mem.Allocator, entries: []const Entry, label: [:0]const u8, text: []const u8) ?[]const u8 {
    const Handle = @FieldType(Entry, "handle");
    imgui.inspector.row(label);
    const current = Handle.parse(text) catch Handle{ .value = 0 };
    var preview_buffer: [64:0]u8 = undefined;
    const preview: [:0]const u8 = if (current.value == 0)
        "None"
    else if (RegistryIndex.find(Entry, entries, current)) |entry|
        imgui.c_string.terminate(&preview_buffer, entry.name)
    else
        imgui.c_string.terminate(&preview_buffer, text);
    if (!ig.beginCombo("##value", preview.ptr, .{})) return null;
    defer ig.endCombo();
    if (ig.selectableEx("None", current.value == 0, .{}, .{ .x = 0, .y = 0 }) and current.value != 0) {
        return std.fmt.allocPrint(allocator, "{f}", .{Handle{ .value = 0 }}) catch null;
    }
    for (entries) |entry| {
        if (ig.selectableEx(entry.name, entry.handle.eql(current), .{}, .{ .x = 0, .y = 0 }) and !entry.handle.eql(current)) {
            return std.fmt.allocPrint(allocator, "{f}", .{entry.handle}) catch null;
        }
    }
    return null;
}

/// What an entity picker chose: no entity, or one.
const PickedEntity = union(enum) { none, entity: EntityUuid };

/// An entity of the scene picked by its tag, or none — never an override entry, which is no entity.
fn pickEntity(comptime Document: type, document: *Document, current: ?EntityUuid) ?PickedEntity {
    var preview_buffer: [engine.scene.Tag.capacity:0]u8 = undefined;
    const preview: [:0]const u8 = if (current) |uuid|
        (if (document.scene.contains(uuid)) imgui.c_string.terminate(&preview_buffer, document.findLabel(uuid) orelse "(untagged)") else "(an entity the scene lacks)")
    else
        "None";
    if (!ig.beginCombo("##value", preview.ptr, .{})) return null;
    defer ig.endCombo();
    if (ig.selectableEx("None", current == null, .{}, .{ .x = 0, .y = 0 }) and current != null) return .none;
    for (document.scene.uuids()) |uuid| {
        if (document.scene.isOverrideEntry(uuid)) continue;
        var label: [64]u8 = undefined;
        const text = std.fmt.bufPrintSentinel(&label, "{s}##{f}", .{ document.findLabel(uuid) orelse "(untagged)", uuid }, 0) catch continue;
        const chosen = if (current) |known| known.eql(uuid) else false;
        if (ig.selectableEx(text, chosen, .{}, .{ .x = 0, .y = 0 }) and !chosen) return .{ .entity = uuid };
    }
    return null;
}

fn findName(names: []const []const u8, name: []const u8) ?usize {
    for (names, 0..) |candidate, index| if (std.mem.eql(u8, candidate, name)) return index;
    return null;
}

fn readInt(current: ?std.json.Value) ?i64 {
    const json = current orelse return null;
    return switch (json) {
        .integer => |number| number,
        .number_string => |text| std.fmt.parseInt(i64, text, 10) catch null,
        else => null,
    };
}

fn readFloat(current: ?std.json.Value) ?f32 {
    const json = current orelse return null;
    return switch (json) {
        .integer => |number| @floatFromInt(number),
        .float => |number| @floatCast(number),
        .number_string => |text| std.fmt.parseFloat(f32, text) catch null,
        else => null,
    };
}

fn readMemberFloat(current: ?std.json.Value, name: []const u8) ?f32 {
    const json = current orelse return null;
    if (json != .object) return null;
    return readFloat(json.object.get(name));
}

/// A number as the file writes it: its shortest text, so an `f32` is written as the `f32` it is.
fn writeNumber(allocator: std.mem.Allocator, comptime format: []const u8, args: anytype) ?std.json.Value {
    return .{ .number_string = std.fmt.allocPrint(allocator, format, args) catch return null };
}

/// `value`'s default as a JSON value: what an optional turned on starts as.
fn readDefault(allocator: std.mem.Allocator, value: described.Value) ?std.json.Value {
    var buffer: [GameComponents.capacity]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    var jws: std.json.Stringify = .{ .writer = &writer };
    described.writeDefault(value, &jws) catch return null;
    return std.json.parseFromSliceLeaky(std.json.Value, allocator, writer.buffered(), .{ .parse_numbers = false }) catch null;
}

test "a field written into a component's JSON keeps the rest, makes the objects on its way, and a whole value replaces it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var out: [GameComponents.capacity]u8 = undefined;
    const json =
        \\{"charges":3,"rate":2.50,"at":{"x":1,"y":2}}
    ;
    // A number's text is kept as the file has it: 2.50 is not rewritten as 2.5.
    try std.testing.expectEqualStrings(
        \\{"charges":7,"rate":2.50,"at":{"x":1,"y":2}}
    , try writeAt(allocator, json, &.{"charges"}, .{ .number_string = "7" }, &out));
    try std.testing.expectEqualStrings(
        \\{"charges":3,"rate":2.50,"at":{"x":1,"y":9}}
    , try writeAt(allocator, json, &.{ "at", "y" }, .{ .number_string = "9" }, &out));
    // A field the file leaves out, inside a struct it leaves out too.
    try std.testing.expectEqualStrings(
        \\{"charges":3,"rate":2.50,"at":{"x":1,"y":2},"inner":{"depth":1}}
    , try writeAt(allocator, json, &.{ "inner", "depth" }, .{ .number_string = "1" }, &out));
    try std.testing.expectEqualStrings("true", try writeAt(allocator, json, &.{}, .{ .bool = true }, &out));
}

test "more than a game component holds is refused, and the value is kept" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: [GameComponents.capacity]u8 = undefined;
    const long = try arena.allocator().alloc(u8, GameComponents.capacity);
    @memset(long, 'a');
    try std.testing.expectError(error.CapacityExceeded, writeAt(arena.allocator(), "{}", &.{"name"}, .{ .string = long }, &out));
}

const document_file = @import("../document/document.zig");
const TestDocument = document_file.Document(.scene2d);

const test_node: described.Component = .{ .name = "node", .value = .{ .@"struct" = &.{
    .{ .name = "charges", .value = .{ .int = .{ .min = 0, .max = 255, .default = 3 } } },
    .{ .name = "at", .value = .{ .vector = .{ .len = 2 } } },
} } };

/// A 2D document of three entities — `keeper`, `lantern` with a game component of its own, and `rock`
/// with none — in a scene file of its own.
fn openTestDocument(tmp: *std.testing.TmpDir, document: *TestDocument, status: anytype, registry_index: *RegistryIndex) !void {
    var scene = TestDocument.Scene.init(std.testing.allocator);
    defer scene.deinit();
    var lantern_game: GameComponents = .{};
    try lantern_game.put("glow",
        \\{"level":2}
    );
    try scene.put(test_keeper, .{ .tag = try .fromText("keeper"), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } } });
    try scene.put(test_lantern, .{ .tag = try .fromText("lantern"), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .game = lantern_game });
    try scene.put(test_rock, .{ .tag = try .fromText("rock"), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } } });
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try scene.save(&out.writer, null);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "level.json", .data = out.written() });
    const path = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "level.json" });
    defer std.testing.allocator.free(path);
    try document.init(std.testing.allocator, std.testing.io, undefined, undefined, registry_index, "registry.json", status, path, .scene);
}

const test_keeper: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000031);
const test_lantern: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000032);
const test_rock: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000033);

test "a game component added gives each selected entity that lacks it its default, an edit carries one field, and removing the last takes the game component away" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var status: @import("../ui/Status.zig") = .{};
    var registry_index: RegistryIndex = .empty(std.testing.allocator);
    defer registry_index.deinit();
    var document: TestDocument = undefined;
    try openTestDocument(&tmp, &document, &status, &registry_index);
    defer document.deinit();

    try document.selection.add(std.testing.allocator, test_keeper);
    try document.selection.add(std.testing.allocator, test_lantern);
    try addToSelection(TestDocument, &document, &test_node);
    // The keeper had no game component; the lantern keeps its own beside the one added.
    try std.testing.expectEqualStrings(
        \\{"charges":3,"at":{"x":0,"y":0}}
    , document.scene.get(test_keeper, .game).?.find("node").?);
    try std.testing.expectEqual(@as(usize, 2), document.scene.get(test_lantern, .game).?.count());
    try std.testing.expect(!document.scene.has(test_rock, .game));

    // The keeper's charges edited by hand first: an edit of `at.y` leaves each one's charges its own.
    var out: [GameComponents.capacity]u8 = undefined;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try document.scene.get(test_keeper, .game).?.put("node", try writeAt(arena.allocator(), document.scene.get(test_keeper, .game).?.find("node").?, &.{"charges"}, .{ .number_string = "9" }, &out));
    var path: Path = .{};
    try path.append("at");
    try path.append("y");
    try writeToSelection(TestDocument, &document, arena.allocator(), "node", .{ .path = path, .value = .{ .number_string = "5" } });
    try std.testing.expectEqualStrings(
        \\{"charges":9,"at":{"x":0,"y":5}}
    , document.scene.get(test_keeper, .game).?.find("node").?);
    try std.testing.expectEqualStrings(
        \\{"charges":3,"at":{"x":0,"y":5}}
    , document.scene.get(test_lantern, .game).?.find("node").?);

    removeFromSelection(TestDocument, &document, "node");
    // The keeper held nothing else, so its game component goes; the lantern's glow stays.
    try std.testing.expect(!document.scene.has(test_keeper, .game));
    try std.testing.expectEqualStrings(
        \\{"level":2}
    , document.scene.get(test_lantern, .game).?.find("glow").?);
    try std.testing.expectEqual(@as(usize, 1), document.scene.get(test_lantern, .game).?.count());
}

test "an entity's game components draw by the game's description, by their JSON without one, and a component the game lacks says so" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var status: @import("../ui/Status.zig") = .{};
    var registry_index: RegistryIndex = .empty(std.testing.allocator);
    defer registry_index.deinit();
    var document: TestDocument = undefined;
    try openTestDocument(&tmp, &document, &status, &registry_index);
    defer document.deinit();
    try document.selection.add(std.testing.allocator, test_lantern);
    try document.scene.get(test_lantern, .game).?.put("node",
        \\{"charges":4,"kind":"rock","tint":{"r":1,"g":0,"b":0,"a":1},"home":"00000000-0000-4000-8000-000000000031","cap":null,"drops":[]}
    );

    const level: described.Value = .{ .int = .{ .min = 0, .max = 255, .default = 3 } };
    const every_kind = [_]described.Component{.{ .name = "node", .value = .{ .@"struct" = &.{
        .{ .name = "charges", .value = level },
        .{ .name = "kind", .value = .{ .@"enum" = .{ .names = &.{ "tree", "rock" } } } },
        .{ .name = "rate", .value = .{ .float = 0.5 } },
        .{ .name = "lit", .value = .{ .bool = true } },
        .{ .name = "at", .value = .{ .vector = .{ .len = 3 } } },
        .{ .name = "tint", .value = .{ .color = .{ 1, 1, 1, 1 } } },
        .{ .name = "label", .value = .{ .text = .{ .capacity = 16 } } },
        .{ .name = "icon", .value = .{ .asset = .{ .kind = .texture } } },
        .{ .name = "home", .value = .{ .entity = described.nil_uuid } },
        .{ .name = "cap", .value = .{ .optional = .{ .child = &level } } },
        .{ .name = "floor", .value = .{ .optional = .{ .child = &level, .present = true } } },
        .{ .name = "drops", .value = .{ .list = .{ .child = &level, .capacity = 4 } } },
        .{ .name = "shape", .value = .other },
        .{ .name = "inner", .value = .{ .@"struct" = &.{.{ .name = "depth", .value = level }} } },
    } } }};

    const context = ig.createContext(null).?;
    defer ig.destroyContext(context);
    const io = ig.getIO().?;
    io.ini_filename = null;
    io.display_size = .{ .x = 800, .y = 600 };
    io.delta_time = 1.0 / 60.0;
    io.backend_flags.renderer_has_textures = true;
    // Described, not described — `glow` is not, and says so — and with no library at all.
    for ([_]?[]const described.Component{ &every_kind, &every_kind, null, null }) |description| {
        ig.newFrame();
        ig.setNextWindowSize(.{ .x = 400, .y = 600 }, .always);
        _ = ig.begin("Inspector", null, .{});
        show(TestDocument, &document, test_lantern, description, &registry_index);
        ig.end();
        ig.render();
    }
    // Drawing changes nothing.
    try std.testing.expectEqualStrings(
        \\{"charges":4,"kind":"rock","tint":{"r":1,"g":0,"b":0,"a":1},"home":"00000000-0000-4000-8000-000000000031","cap":null,"drops":[]}
    , document.scene.get(test_lantern, .game).?.find("node").?);
}
