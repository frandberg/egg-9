/// A linear RGBA colour. Distinct from `Vec4f` by type, which is how a reflected editor tells a
/// tint from four unrelated numbers.
pub const Color = extern struct {
    r: f32,
    g: f32,
    b: f32,
    a: f32,

    pub const white: Color = .{ .r = 1.0, .g = 1.0, .b = 1.0, .a = 1.0 };
    pub const black: Color = .{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 1.0 };
    pub const red: Color = .{ .r = 1.0, .g = 0.0, .b = 0.0, .a = 1.0 };
    pub const green: Color = .{ .r = 0.0, .g = 1.0, .b = 0.0, .a = 1.0 };
    pub const blue: Color = .{ .r = 0.0, .g = 0.0, .b = 1.0, .a = 1.0 };
    pub const yellow: Color = .{ .r = 1.0, .g = 1.0, .b = 0.0, .a = 1.0 };
    pub const magenta: Color = .{ .r = 1.0, .g = 0.0, .b = 1.0, .a = 1.0 };
    pub const turquoise: Color = .{ .r = 0.0, .g = 1.0, .b = 1.0, .a = 1.0 };
};
