//! A bus: what voices play into, and buses into their parent, up to a view's root. A bus's volume,
//! mute and pause apply to everything under it, and a placed voice is heard by the listener of the
//! nearest bus above it that has one (`Audio.setListener`).

const utils = @import("utils");

pub const Handle = utils.DistinctInt(.bus, u32);

pub const Desc = struct {
    /// The bus it plays into; `null` is the root of the view it is made through (`Audio.master`).
    parent: ?Handle = null,
};
