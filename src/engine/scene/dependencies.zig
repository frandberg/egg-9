//! What a scene needs loaded to be spawned, for any kind of scene: the assets its settings and its
//! entities' components name, each listed by the component that names it (`listAssets`), so what a
//! component loads is said once, beside the component. Each kind names the components that load
//! nothing (`names_none`), which `checkListed` holds to.

const std = @import("std");
const asset = @import("asset");

/// A compile error naming each component of `Authored`'s set that neither lists its assets
/// (`listAssets`) nor is named in `names_none`, or is named there and lists them anyway: a component
/// added to a kind's set is a compile error until it says which it is.
pub fn checkListed(comptime Authored: type, comptime names_none: []const Authored.Component) void {
    for (std.enums.values(Authored.Component)) |component| {
        const Type = Authored.Type(component);
        const listed = std.mem.indexOfScalar(Authored.Component, names_none, component) != null;
        const lists = @typeInfo(Type) == .@"struct" and @hasDecl(Type, "listAssets");
        if (listed == lists) @compileError("scene component '" ++ @tagName(component) ++ "': give it a `listAssets` naming what spawning it loads, or name it among the components that load nothing");
    }
}

/// Every asset `of` names that spawning it loads, appended to `handles` — its settings' if they list
/// any, and each component's not in `names_none` — perhaps more than once.
pub fn findAssets(comptime Authored: type, comptime names_none: []const Authored.Component, allocator: std.mem.Allocator, of: *const Authored, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    const Settings = @TypeOf(of.settings);
    if (@typeInfo(Settings) == .@"struct" and @hasDecl(Settings, "listAssets")) try of.settings.listAssets(allocator, handles);
    inline for (comptime std.enums.values(Authored.Component)) |component| {
        if (comptime std.mem.indexOfScalar(Authored.Component, names_none, component) != null) continue;
        var entities = of.constQuery(&.{component});
        while (entities.next()) |entity| try @field(entity, @tagName(component)).listAssets(allocator, handles);
    }
}
