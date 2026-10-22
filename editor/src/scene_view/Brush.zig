//! How the viewport's left button acts on the primary selection's tilemap: the tile brush's settings.
//! A stroke under way is the document's (`Document.stroke`): it is a change to the maps, not a setting.

/// Painting, rather than picking and moving.
painting: bool = false,
/// What a left drag paints: `n` for palette entry `n - 1`. A right drag, or Shift, erases.
tile: u16 = 1,
