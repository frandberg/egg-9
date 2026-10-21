//! A sprite named in authored data: which atlas, and which sprite in it **by name**.
//!
//! The name rather than an index, because `"bolt"` survives the atlas being re-exported in another
//! order, where a stored index silently draws a different shape. The generated `<atlas>_sprites`
//! indices are for code, which is rebuilt with the atlas; this is for data, which outlives a build.
//!
//! Saved in a scene as an object holding the atlas's uuid and the name as a string.
//! `sprite.resolve` turns it into something drawable.

const asset = @import("asset");
const utils = @import("utils");

atlas: asset.AtlasHandle,
/// The sprite's name in the atlas. Longer than 32 bytes is `error.CapacityExceeded` on load, never
/// truncation.
name: utils.BoundedString(32),
