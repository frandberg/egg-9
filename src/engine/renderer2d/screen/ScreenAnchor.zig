//! The component that puts an entity on the screen layer, and everything placed under it: its
//! transform is then in points from `anchor` — a corner, an edge or the centre of the output — y up,
//! scaled by the display's content scale (`screen.place`). A HUD: a coin counter in the top-left
//! corner is a text entity with `.{ .anchor = .top_left }` and a transform 16 points right and some
//! down. What an entity on the screen draws is its sprite, text and shape; it is never lit. An anchor
//! is on a root: under a parent, its points would be measured from somewhere in the world.

const Anchor = @import("screen.zig").Anchor;

anchor: Anchor = .top_left,
