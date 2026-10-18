const utils = @import("utils");

pub const Handle = utils.DistinctInt(.sampler, u32);

pub const Desc = struct {
    min_filter: Filter = .linear,
    mag_filter: Filter = .linear,
    /// How a sample blends between a texture's mip levels: `linear` blends the two nearest the
    /// footprint, `nearest` takes one. Every level a texture has is reachable — a texture of one level
    /// is sampled exactly as it always was, whatever this is.
    mipmap_filter: Filter = .linear,
    address_u: AddressMode = .repeat,
    address_v: AddressMode = .repeat,
    address_w: AddressMode = .repeat,
};

pub const Filter = enum {
    nearest,
    linear,
};

pub const AddressMode = enum {
    repeat,
    mirrored_repeat,
    clamp_to_edge,
    clamp_to_border,
};
