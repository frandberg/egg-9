/// Which shader stages read a range of the constants.
pub const Visibility = packed struct {
    vertex: bool = false,
    fragment: bool = false,
    compute: bool = false,
    mesh: bool = false,
};

/// A range of the constants a pipeline layout declares, in bytes, and the stages that read it.
pub const Range = struct {
    offset: u32 = 0,
    size: u32,
    visibility: Visibility,
};
