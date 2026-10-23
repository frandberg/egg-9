//! Cameras: `Orthographic`, the view whatever draws is handed; `SceneCamera`, the component an entity
//! of a scene is a view by; and two opt-in controllers that move a view. A camera holds no GPU
//! resources and records nothing.

/// A 2D orthographic camera: where the view is in the world, and how much of it a target shows.
pub const Orthographic = @import("Orthographic.zig");
/// The camera component: an entity of a scene that is a view, placed by its transform.
pub const SceneCamera = @import("SceneCamera.zig");
/// A pan-and-zoom controller for `Orthographic`: held keys pan, the scroll wheel zooms, a drag
/// carries the world with the cursor.
pub const PanZoom = @import("PanZoom.zig");
/// A follow controller for `Orthographic`: a dead zone, frame-rate-independent smoothing and level
/// bounds — a side-on game's camera.
pub const Follow = @import("Follow.zig");
