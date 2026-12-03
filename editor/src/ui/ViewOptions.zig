//! What the scene view shows and how its gizmo edits: the toolbar's choices — the grid and its step,
//! snapping, colliders, lighting, the gizmo's handles and axes — the same whichever kind of scene is open, so
//! moving from a 2D scene to a 3D one keeps them. Each view reads them; the commands set them.

const ViewOptions = @This();

/// What the gizmo's handles do — W, E and R.
pub const Tool = enum { translate, rotate, scale };

/// Degrees a turn snaps to, and the step a stretch snaps to, while snapping.
pub const rotate_snap = 15;
pub const scale_snap = 0.25;

show_grid: bool = true,
/// Every body's collider outlined where the game's body would be.
show_colliders: bool = true,
/// The edit view lit as the game lights it — the scene's environment and its lights — or everything at
/// its own colour, which is what placing things in a dark level needs.
show_lighting: bool = true,
tool: Tool = .translate,
/// Move and turn along the entity's own axes rather than the world's. A stretch is always along its
/// own.
local: bool = false,
/// Moves land on the grid, turns on `rotate_snap` degrees, stretches on `scale_snap`. Holding Ctrl or
/// Cmd during a drag does the opposite.
snap: bool = false,
/// The grid's step in world units: where its lines are, and what a move snaps to.
grid_step: f32 = 0.5,
