pub const ColorSpace = enum {
    srgb,
    linear,
};

/// Plain data: field names are the JSON keys and `std.json` derives both directions, so adding a
/// field here adds it to `registry.json` with no serialization code to update.
pub const MetaData = struct {
    color_space: ColorSpace = .linear,

    // Anticipated, not supported: adding either is a format change *and* a pipeline change, so
    // they stay commented until something consumes them. `ops.echoEntry` and `args.parseValue`
    // already handle `bool`, so `generate_mipmaps` needs no tool work.
    // compression: Compression  — no such type yet
    // generate_mipmaps: bool
};
