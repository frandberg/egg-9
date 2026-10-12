const std = @import("std");
const core = @import("core");
const asset = @import("asset");

/// The tilemaps one owner has loaded: one reference each, given back together in `deinit`.
///
/// `AtlasSet`'s twin, for the same reason: `Assets` counts loads, so every load needs exactly one
/// unload, and asking whether a tilemap is loaded says nothing about *whose* reference it is — a map
/// a hosted game loaded is gone when the game unloads it. An editor drawing every tilemap in a scene
/// was keeping this list by hand.
///
/// Headless, unlike `AtlasSet`: a tilemap is data, so a set works without a GPU. Generic over the
/// app's `Config` only because `Assets` is.
pub fn TilemapSet(comptime config: core.Config) type {
    return struct {
        const Self = @This();

        allocator: std.mem.Allocator,
        assets: core.Assets(config),
        loaded: std.ArrayList(asset.TilemapHandle) = .empty,

        pub fn init(allocator: std.mem.Allocator, assets: core.Assets(config)) Self {
            return .{ .allocator = allocator, .assets = assets };
        }

        pub fn deinit(self: *Self) void {
            for (self.loaded.items) |handle| self.assets.unload(.{ .tilemap = handle });
            self.loaded.deinit(self.allocator);
        }

        /// The tilemap, loading it first if this set has not. Valid until this set's `deinit` — and
        /// longer if another owner holds it too.
        pub fn load(self: *Self, handle: asset.TilemapHandle) !*const asset.tilemap {
            if (!self.holds(handle)) {
                // Room first, so recording the reference cannot fail once it has been taken; recorded
                // only after the load succeeded, so a failed one is retried and never given back.
                try self.loaded.ensureUnusedCapacity(self.allocator, 1);
                try self.assets.loadTilemap(handle);
                self.loaded.appendAssumeCapacity(handle);
            }
            return self.assets.tilemap(handle).?;
        }

        /// Whether this set holds a reference to `handle` — not whether it is loaded.
        pub fn holds(self: *const Self, handle: asset.TilemapHandle) bool {
            for (self.loaded.items) |held| if (held.eql(handle)) return true;
            return false;
        }
    };
}
