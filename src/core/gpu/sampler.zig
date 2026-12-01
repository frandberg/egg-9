const utils = @import("utils");

pub const Handle = utils.DistinctInt(.sampler, u32);

pub const Desc = struct {
    min_filter: Filter = .linear,
    mag_filter: Filter = .linear,
    /// How a sample blends between a texture's mip levels: `linear` blends the two nearest the
    /// footprint, `nearest` takes one. Every level a texture has is reachable; a texture of one level
    /// samples the same whatever this is.
    mipmap_filter: Filter = .linear,
    address_u: AddressMode = .repeat,
    address_v: AddressMode = .repeat,
    address_w: AddressMode = .repeat,
    /// How many samples along a steep footprint a sample may take, so a texture seen at a grazing
    /// angle — a floor into the distance — stays sharp along it. 1 is none; more is held to
    /// `Limits.max_sampler_anisotropy`, which is 1 on a device without it.
    max_anisotropy: f32 = 1,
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
