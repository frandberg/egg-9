//! 3D scenes: the authored side. A `Scene3D` is a 3D scene asset deserialized — entities holding the
//! engine's 3D components and nothing else (`Components`), each found by its tag, and the settings it
//! has one of. How it is stored and saved, the tag rules and the hierarchy are every kind's
//! (`engine.scene`); what is here is the component set, the settings, the rules a 3D scene keeps and
//! loading one (`load`). Prefabs are a 2D scene's alone, until a 3D one needs them.
//!
//! Nothing here runs: a scene's entities are spawned by `engine.World3D`, or by an app's own.

const storage = @import("../scene/storage/storage.zig");

pub const Components = @import("Components.zig");
/// What a 3D scene holds one of beside its entities: its environment, clear color, gravity and
/// starting camera. See `Settings.zig`.
pub const Settings = @import("Settings.zig");
/// A 3D scene asset deserialized: entities of the engine's 3D components, and its settings.
pub const Scene3D = storage.Store(Components, Settings, .scene3d);

/// Load the 3D scene asset `handle`, deserialized and checked. See `load.zig`.
pub const load = @import("load.zig").load;
pub const LoadError = @import("load.zig").LoadError;
/// The rules a 3D scene keeps, as `load` checks them.
pub const check = @import("load.zig").check;
pub const CheckError = @import("load.zig").CheckError;
/// What a 3D scene needs loaded to be spawned. See `dependencies.zig`.
pub const findAssets = @import("dependencies.zig").findAssets;

test {
    _ = @import("Components.zig");
    _ = @import("Settings.zig");
    _ = @import("load.zig");
    _ = @import("dependencies.zig");
}
