//! Cameras: `Camera`, a camera of any kind — what a world views itself through and a renderer is
//! handed; its kinds, `Orthographic` and `Perspective`; `SceneCamera`, the component an entity of a
//! scene is a camera by; and opt-in controllers that move a camera. A camera holds no GPU resources and
//! records nothing.
//!
//! `cameras.zig`, not `camera.zig`: a case-insensitive disk takes that for `Camera.zig`.

/// A camera of any kind, a tagged union of them. See `Camera.zig`.
pub const Camera = @import("Camera.zig").Camera;

/// An orthographic camera: where the view is in the world, and how much of it a target shows, the
/// same at every distance.
pub const Orthographic = @import("Orthographic.zig");
/// A perspective camera: where the eye is and how wide it sees, what it shows widening with distance.
pub const Perspective = @import("Perspective.zig");
/// A camera's map from a target's NDC to the world, as an affine: what `Camera.ndcToWorld` returns.
pub const NdcToWorld = @import("NdcToWorld.zig");
/// The camera component: an entity of a scene that is a view, placed by its transform.
pub const SceneCamera = @import("SceneCamera.zig");
/// A pan-and-zoom controller for a `Camera` over a 2D world: held keys pan, the scroll wheel zooms, a
/// drag carries the world with the cursor.
pub const PanZoom2D = @import("PanZoom2D.zig");
/// A follow controller for a `Camera` over a 2D world: a dead zone, frame-rate-independent smoothing
/// and level bounds — a side-on game's camera.
pub const Follow2D = @import("Follow2D.zig");
/// A fly controller for a `Camera` over a 3D world: held keys move it in its own frame, the cursor
/// turns it while a button is held, kept level.
pub const Fly3D = @import("Fly3D.zig");
/// An orbit controller for a `Camera` over a 3D world: a drag turns it round the point it looks at,
/// another slides both, the wheel brings it nearer — kept level.
pub const Orbit3D = @import("Orbit3D.zig");
