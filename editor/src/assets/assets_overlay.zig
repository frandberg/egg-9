//! An `Assets` over another that answers some entries itself and passes the rest on: how the editor
//! decides what it and the game it plays see — painted maps (`TileEdits`), the scene being edited
//! (`play/ServedScene`), scenes and prefabs from their sources (`SourceAssets`) — without changing a
//! loaded asset.

const std = @import("std");
const engine = @import("egg-9");

const Assets = engine.Assets;

/// A vtable for an overlay whose context is a `*Self`: each entry `Answers` declares under the
/// vtable's own name — taking `*anyopaque` and the handle — is used as it is, and every other entry is
/// passed through to `@field(self, inner)`, loads and unloads included, so the counting stays the
/// inner one's.
pub fn vtable(comptime Self: type, comptime inner: []const u8, comptime Answers: type) Assets.VTab {
    var table: Assets.VTab = undefined;
    for (@typeInfo(Assets.VTab).@"struct".field_names) |name| {
        @field(table, name) = if (@hasDecl(Answers, name)) answer(name, Answers) else forward(Self, inner, name);
    }
    return table;
}

/// A vtable for a test's fake: the entries `Answers` declares, and every other one unreachable — the
/// subject being which calls an overlay answers and which it passes on.
pub fn fake(comptime Answers: type) Assets.VTab {
    var table: Assets.VTab = undefined;
    for (@typeInfo(Assets.VTab).@"struct".field_names) |name| {
        @field(table, name) = if (@hasDecl(Answers, name)) answer(name, Answers) else unexpected(name);
    }
    return table;
}

/// `Answers`' function for the entry `name`, its errors narrowed onto `Assets.Error` where it returns
/// more (`core.boundary`): an answer keeps the error sets of what it calls.
fn answer(comptime name: []const u8, comptime Answers: type) @FieldType(Assets.VTab, name) {
    const Want = @FieldType(Assets.VTab, name);
    const have = &@field(Answers, name);
    return if (@TypeOf(have) == Want) have else engine.boundary.narrowing(Want, have);
}

fn unexpected(comptime name: []const u8) @FieldType(Assets.VTab, name) {
    const info = @typeInfo(@typeInfo(@FieldType(Assets.VTab, name)).pointer.child).@"fn";
    return switch (info.param_types.len) {
        1 => &struct {
            fn call(_: *anyopaque) info.return_type.? {
                unreachable;
            }
        }.call,
        2 => &struct {
            fn call(_: *anyopaque, _: info.param_types[1].?) info.return_type.? {
                unreachable;
            }
        }.call,
        else => @compileError("assets_overlay: VTab." ++ name ++ " takes neither (ctx) nor (ctx, handle)"),
    };
}

/// `VTab.<name>`, passed through to `@field(self, inner)` — every entry takes the context, and one handle
/// or nothing.
fn forward(comptime Self: type, comptime inner: []const u8, comptime name: []const u8) @FieldType(Assets.VTab, name) {
    const info = @typeInfo(@typeInfo(@FieldType(Assets.VTab, name)).pointer.child).@"fn";
    return switch (info.param_types.len) {
        1 => &struct {
            fn call(ctx: *anyopaque) info.return_type.? {
                const self: *Self = @ptrCast(@alignCast(ctx));
                const target: Assets = @field(self, inner);
                return @field(target.vtab, name)(target.ctx);
            }
        }.call,
        2 => &struct {
            fn call(ctx: *anyopaque, handle: info.param_types[1].?) info.return_type.? {
                const self: *Self = @ptrCast(@alignCast(ctx));
                const target: Assets = @field(self, inner);
                return @field(target.vtab, name)(target.ctx, handle);
            }
        }.call,
        else => @compileError("assets_overlay: VTab." ++ name ++ " takes neither (ctx) nor (ctx, handle)"),
    };
}
