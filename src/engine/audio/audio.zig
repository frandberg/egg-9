//! Audio in a scene: the `Source` component — a sound an entity plays from where it is — and the
//! `SourceSet` that plays entities' sources, in either kind of world. What it plays through is the
//! `Audio` an app is handed (`engine.Audio`).

/// The audio source component. See `Source.zig`.
pub const Source = @import("Source.zig");
/// Entities' sources playing, each placed by its entity. See `SourceSet.zig`.
pub const SourceSet = @import("SourceSet.zig");

test {
    _ = @import("Source.zig");
    _ = @import("SourceSet.zig");
}
