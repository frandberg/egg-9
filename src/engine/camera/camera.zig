pub const Orthographic = @import("Orthographic.zig");
/// An opt-in pan-and-zoom controller for `Orthographic`. See its header for why it is not part of
/// the camera.
pub const PanZoom = @import("PanZoom.zig");
/// An opt-in follow controller for `Orthographic`: dead zone, frame-rate-independent smoothing and
/// level bounds. What a side-on game's camera wants.
pub const Follow = @import("Follow.zig");
