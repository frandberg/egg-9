pub const Usage = enum {
    color,
    normal,
    data,
};

pub const ColorSpace = enum {
    srgb,
    linear,
};

/// Plain data: field names are the JSON keys and `std.json` derives both directions, so adding a
/// field here adds it to `registry.json` with no serialization code to update.
pub const MetaData = struct {
    color_space: ColorSpace = .linear,
    usage: Usage = .color,

    //Add these when we suport them
    //compresstion: Compression
    //generate_mipmaps: bool
};
