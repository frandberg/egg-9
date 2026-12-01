//! Cameras: `Camera`, a camera of any kind — what a world views itself through and a renderer is
//! handed; `Orthographic`, the one kind so far; `SceneCamera`, the component an entity of a scene is a
//! camera by; and two opt-in controllers that move a camera of any kind. A camera holds no GPU
//! resources and records nothing.
//!
//! `cameras.zig`, not `camera.zig`: a case-insensitive disk takes that for `Camera.zig`.

/// A camera of any kind, a tagged union of them. See `Camera.zig`.
pub const Camera = @import("Camera.zig").Camera;

/// A 2D orthographic camera: where the view is in the world, and how much of it a target shows.
pub const Orthographic = @import("Orthographic.zig");
/// A camera's map from a target's NDC to the world, as an affine: what `Camera.ndcToWorld` returns.
pub const NdcToWorld = @import("NdcToWorld.zig");
/// The camera component: an entity of a scene that is a view, placed by its transform.
pub const SceneCamera = @import("SceneCamera.zig");
/// A pan-and-zoom controller for a `Camera`: held keys pan, the scroll wheel zooms, a drag
/// carries the world with the cursor.
pub const PanZoom2D = @import("PanZoom2D.zig");
/// A follow controller for a `Camera`: a dead zone, frame-rate-independent smoothing and level
/// bounds — a side-on game's camera.
pub const Follow2D = @import("Follow2D.zig");
