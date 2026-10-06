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
    /// Authoring intent, read by nothing yet — neither the build nor the runtime looks at it, and
    /// `.normal`/`.data` are never constructed. It still ships in `manifest.json`, since `MetaData`
    /// is shared with the registry. Recorded rather than removed: dropping it would rewrite every
    /// committed `registry.json`, and the field is the natural home for the mipmap and colour-space
    /// decisions a real texture pipeline will need.
    usage: Usage = .color,

    // Anticipated, not supported: adding either is a format change *and* a pipeline change, so
    // they stay commented until something consumes them. `ops.echoEntry` and `args.parseValue`
    // already handle `bool`, so `generate_mipmaps` needs no tool work.
    // compression: Compression  — no such type yet
    // generate_mipmaps: bool
};
