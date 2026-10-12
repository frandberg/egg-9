const asset = @import("asset");
const utils = @import("utils");

/// A sprite named in authored data: which atlas, and which sprite in it **by name**.
///
/// The name rather than an index, because `"bolt"` survives the atlas being re-exported in another
/// order, where a stored index silently draws a different shape. The generated `<atlas>_sprites`
/// indices are for code, which is rebuilt with the atlas; this is for data, which outlives a build.
///
/// Plain data, so it serializes in a scene by reflection with no code of its own: an object holding
/// the atlas's uuid and the name as a string. `AssetSet.resolveSprite` turns it into something drawable.
atlas: asset.AtlasHandle,
/// 32 bytes is longer than any sprite name an atlas tool produces from a filename; overflowing it is
/// `error.CapacityExceeded` on load, never truncation.
name: utils.BoundedString(32),
