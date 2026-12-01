//! A light at its entity: a colour and an intensity every kind has, and a `kind` holding what one kind
//! has of its own. Lights everything in its group (`Renderer3D.addLight`), unshadowed unless its kind
//! says.

const math = @import("math");

/// Linear; its brightness is `intensity`.
color: math.Color = .{ .r = 1, .g = 1, .b = 1, .a = 1 },
/// For a directional light, the light falling on a surface square to it (an illuminance); for a point
/// light, how bright it is in any direction, so that a surface square to it `d` away gets
/// `intensity / d²`. A white surface square to a directional light of `π` is drawn white, near enough:
/// what it reflects is spread over half a sphere.
intensity: f32 = 1,
kind: Kind = .{ .point = .{} },

pub const Kind = union(enum) {
    /// Light from far away along its entity's +z — the sun. One to a group.
    directional: Directional,
    /// Light from its entity's position, every way, falling off with distance to nothing at `range`.
    point: Point,
};

pub const Directional = struct {
    /// Whether it casts a shadow, and how: `null` for none.
    shadow: ?Shadow = null,
};

/// A directional light's shadow: every mesh that casts one (`Mesh.cast_shadows`) shadowing what is
/// behind it from the light, out to `distance` from the camera.
pub const Shadow = struct {
    /// How far from the camera shadows reach, in world units; past it everything is lit. Shorter is
    /// sharper: one map covers it all.
    distance: f32 = 40,
};

pub const Point = struct {
    /// How far it reaches, in world units, scaled by the larger axis of its entity's scale: it falls to
    /// nothing there, smoothly, so a light's reach is a bound to cull by.
    range: f32 = 10,
};
