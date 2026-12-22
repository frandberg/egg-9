//! The rig format: a 2D skeleton of bones, the slots its parts are drawn in, and the parts — atlas
//! sprites, or shapes in one color — that a slot can show. What a clip (`RigClip.zig`) animates, and what entities name to be
//! drawn as a jointed figure (`engine.rig2d`).
//!
//! ```json
//! {
//!   "format": "egg9.rig", "version": 8,
//!   "pixels_per_unit": 100,
//!   "bones": [
//!     { "name": "root" },
//!     { "name": "torso", "parent": "root", "y": 40, "length": 50 },
//!     { "name": "arm_r", "parent": "torso", "x": 10, "y": 45, "rotation": -80, "length": 30 },
//!     { "name": "elbow_cap", "parent": "torso", "x": 10, "y": 45 },
//!     { "name": "hand_target", "parent": "root", "x": 60, "y": 60 }
//!   ],
//!   "slots": [
//!     { "name": "body", "bone": "torso", "attachment": "body" },
//!     { "name": "arm_l", "bone": "torso" },
//!     { "name": "hand_r_item", "bone": "arm_r", "attachment": "sword" }
//!   ],
//!   "attachments": [
//!     { "name": "body", "atlas": "<atlas uuid>", "sprite": "body", "y": 20 },
//!     { "name": "sword", "atlas": "<atlas uuid>", "sprite": "sword", "x": 28, "rotation": -90,
//!       "points": [{ "name": "tip", "x": 40 }] },
//!     { "name": "belly", "atlas": "<atlas uuid>", "sprite": "belly", "y": 20,
//!       "mesh": { "grid": { "columns": 2, "rows": 4 }, "bone": "torso", "skin": { "bones": ["root", "torso"] } } },
//!     { "name": "arm_r_shape", "shape": { "kind": "rounded", "length": 30, "widths": [10, 8], "overlaps": [4, 1],
//!       "roundness": 1, "color": "#8b5a37" } }
//!   ],
//!   "constraints": [
//!     { "name": "reach_r", "ik": { "bones": ["torso", "arm_r"], "target": "hand_target", "bend": "negative" } },
//!     { "name": "elbow_helper", "transform": { "bone": "elbow_cap", "target": "arm_r", "rotate": 0.5 } }
//!   ],
//!   "groups": [
//!     { "name": "figure", "light": 135, "light_space": "figure",
//!       "outline": { "width": 2, "color": [0, 0, 0, 1] },
//!       "shade": { "offset": 2, "darkness": 0.3 },
//!       "inner_edge": { "width": 1, "color": [0, 0, 0, 0.8] },
//!       "slots": [
//!         { "slot": "body" },
//!         { "slot": "arm_l", "edge": false },
//!         { "slot": "hand_r_item", "tone": 0.85, "tone_gradient": { "bone": "arm_r", "distance": 12 },
//!           "edge_fade": { "bone": "arm_r", "near": 4, "far": 10 }, "shadow": { "offset": 3, "darkness": 0.25 } }
//!       ] }
//!   ],
//!   "masks": [
//!     { "name": "upper", "bones": [{ "bone": "torso" }, { "bone": "arm_r", "children": true }] }
//!   ]
//! }
//! ```
//!
//! **Units.** Positions and lengths are in the rig's pixels, `pixels_per_unit` of them to a world unit,
//! as an atlas's art is; angles in degrees, counterclockwise; +x right and +y up, as the world's.
//!
//! **A bone's transform is relative to its parent's** — moved, turned, scaled along and across itself
//! and sheared — and its parent comes earlier in `bones`, so a bone's world transform is its parent's
//! composed with its own, in file order. A bone names no parent only at the root of a tree.
//!
//! **A slot is a place a part is drawn**, on a bone, showing one attachment or none; slots are drawn in
//! file order, the first behind. **An attachment is a part**: an atlas sprite placed on the bone of the
//! slot showing it, its center at (`x`, `y`) turned and scaled as it says, with named points — a blade's
//! tip, a grip — that a game reads where they are. Any slot may show any attachment.
//!
//! **A part may be a shape in one color instead of a sprite** (`shape`, `Shape`): a rounded box or an
//! ellipse laid along its frame's x axis — from its head at the attachment's (`x`, `y`) to its tail
//! `length` on, reaching `overlaps` before the head and past the tail so neighbors overlap at a joint —
//! `widths` wide at its head and its tail, so it tapers. What a figure's proportions are built from
//! before any art exists; the part is later given a sprite in its place, the slots and clips naming it
//! as they did.
//!
//! **A part may be a mesh** (`mesh`): its sprite drawn as triangles whose corners move apart, so it
//! squashes, stretches and bends where a quad could only turn and scale. Its vertices are places on the
//! sprite's image — given one by one with the triangles over them, or as a grid over the whole sprite —
//! and each is moved by the bone of the slot showing the part, as a quad's corners are, or by bones it
//! is weighted to: given per vertex, or worked out from how near each listed bone is at rest (`skin`).
//! A weighted mesh is laid out on a bone (`bone`), its placement relative to that bone at rest, and its
//! vertices follow each of their bones as that bone moves from its rest. A clip may move each vertex
//! too (`RigClip.DeformTrack`).
//!
//! **A constraint moves bones toward where another says** (`constraints`, `Constraint`), after a clip
//! and the game have posed them, in file order: a `transform` constraint eases a bone toward another
//! bone's transform — a helper bone that keeps a skinned joint from pinching, a part that follows
//! another — and an `ik` constraint turns one bone, or a chain of two, so its end reaches a target —
//! a foot planted, a hand on a grip. An ik constraint may stretch its bones to reach a target past
//! them, and compress them — shortening them as posed rather than bending further — to land on one
//! nearer than their posed reach (`Constraint.Ik`). Each reads the bones as the constraints before it
//! left them, so a constraint's target is moved by no later one.
//!
//! **A group draws slots as one silhouette** (`groups`, `Group`): its slots — each in one group at
//! most — are drawn flat together, outlined around their whole shape, shaded on the side away from the
//! light, edged where a later slot of the group lies over an earlier one, each slot toned and casting a
//! shadow onto the group's earlier slots as it says — a figure's limbs and body under one outline, while
//! a head or a weapon outside the group keeps the outline drawn into its art. The group keeps the
//! slots' draw order: a slot outside it drawn between two of its slots is drawn between them. Its
//! lengths are in the rig's pixels, or the screen's points (`unit`); its light a direction in the world,
//! or in the rig's own frame, turned and mirrored with the figure (`light_space`).
//!
//! **A mask names bones a clip layer is limited to** (`masks`, `Mask`): a clip played on a layer with a
//! mask applies only what it keys of the mask's bones and of the slots on them, so an upper body's
//! attack plays over a walk's legs (`mask` in `engine.rig2d.RigSet.PlayOptions`). Each entry is a bone, and
//! with `children` every bone under it too.
//!
//! **Versions.** A version-1 file is read as a version-2 file without meshes, either as a version-3
//! file without constraints, any before 4 as a version-4 file without groups, any before 5 as a
//! version-5 file whose groups are lit in the world and edge every slot, any before 6 as a version-6
//! file whose ik constraints neither compress nor stretch one bone, any before 7 as a version-7 file
//! without masks, and any as a version-8 file without shapes: the version says which reader a file
//! needs, so a reader of an older version refuses a file that may hold what it lacks by its version, not
//! by a field it does not know.
//!
//! Every name is UTF-8 and not empty; names are unique among bones, among slots, among attachments,
//! among constraints, among groups, among masks, and among one attachment's points. The atlases are named inside the file, as a
//! tilemap's is.

const std = @import("std");
const envelope = @import("envelope.zig");
const isUuidText = @import("uuid_text.zig").isUuidText;

const Rig = @This();

/// What `registry.json` stores for a rig: nothing (`src/assets/CLAUDE.md`).
pub const MetaData = struct {};

pub const format_name = "egg9.rig";
pub const format_version = 8;
/// The oldest version read, as a file of this version without what later ones added.
pub const oldest_format_version = 1;

pub const Bone = struct {
    name: []const u8,
    /// The bone it hangs from, earlier in `bones`; none at a tree's root.
    parent: ?[]const u8 = null,
    /// How far along itself the bone reaches: where a child at its end is placed, and what an editor
    /// draws. In the rig's pixels.
    length: f32 = 0,
    x: f32 = 0,
    y: f32 = 0,
    /// Degrees, counterclockwise from its parent's x axis.
    rotation: f32 = 0,
    /// Along the bone, and across it.
    scale_x: f32 = 1,
    scale_y: f32 = 1,
    /// Degrees each axis is turned beyond the rotation: the x axis by `shear_x`, the y axis by
    /// `shear_y`, so a bone may be skewed as well as stretched — foreshortening faked.
    shear_x: f32 = 0,
    shear_y: f32 = 0,
    /// What of its parent the bone takes on.
    inherit: Inherit = .normal,
};

pub const Inherit = enum {
    /// All of it: placed, turned, scaled and sheared by its parent.
    normal,
    /// Placed and turned by its parent, at its own scale: a head that does not stretch with its torso.
    no_scale,
    /// Placed and scaled by its parent, turned only by itself: a cape that stays upright.
    no_rotation,
    /// Placed by its parent alone.
    translation_only,
};

pub const Slot = struct {
    name: []const u8,
    bone: []const u8,
    /// The attachment it shows at rest; none for an empty slot.
    attachment: ?[]const u8 = null,
    /// Its tint, linear RGBA, multiplying the part's texels.
    color: [4]f32 = .{ 1, 1, 1, 1 },
};

/// A part: an atlas's sprite (`atlas` and `sprite`), or a shape (`shape`) — exactly one of them.
pub const Attachment = struct {
    name: []const u8,
    /// The atlas's uuid, as text; none for a shape.
    atlas: ?[]const u8 = null,
    /// A sprite name in that atlas; none for a shape.
    sprite: ?[]const u8 = null,
    /// The part drawn as a shape in one color, in place of a sprite; none for a sprite.
    shape: ?Shape = null,
    /// A sprite's center, or a shape's head, on the bone, in the rig's pixels.
    x: f32 = 0,
    y: f32 = 0,
    rotation: f32 = 0,
    scale_x: f32 = 1,
    scale_y: f32 = 1,
    /// Named places on the part, in its own frame: what a game reads to spawn an effect at a blade's
    /// tip or line a weapon's grip up with a hand.
    points: []const Point = &.{},
    /// The sprite drawn as a mesh, in place of its quad; none draws the quad. A shape has none.
    mesh: ?Mesh = null,
};

/// A part drawn as a shape in one flat color: laid along the part's x axis from its head at the origin
/// to its tail `length` on, and reaching `overlaps[0]` before the head and `overlaps[1]` past the tail,
/// so a limb's shape overlaps its neighbors at the joints; `widths[0]` wide across at the head end and
/// `widths[1]` at the tail end, centered on the axis, so it tapers between. Its own length, not its
/// bone's: an attachment is any slot's, on any bone. Placed, turned and scaled by its attachment as a
/// sprite is — a bone stretched along or across stretches it — and drawn antialiased at any size.
pub const Shape = struct {
    kind: ShapeKind = .rounded,
    /// From the head to the tail, in the rig's pixels: 0 or more.
    length: f32,
    /// How wide it is at the head end and at the tail end, in the rig's pixels: each above 0.
    widths: [2]f32,
    /// How far it reaches before the head and past the tail, in the rig's pixels: each 0 or more, the
    /// whole of it — `length` and both — above 0.
    overlaps: [2]f32 = .{ 0, 0 },
    /// A rounded shape's ends, from 0 (square corners) to 1 (fully round, a capsule); none is 1. A
    /// corner's radius is this much of the largest that end takes — half its width when the shape does
    /// not taper, the circle touching the end and both sides when it does — both ends' made smaller
    /// alike where the whole length cannot hold them, and none larger than the shape. An ellipse has
    /// none.
    roundness: ?f32 = null,
    /// Its color as sRGB hex, `#rrggbb` or `#rrggbbaa` with a linear alpha — what a color picker shows;
    /// multiplied by its slot's tint.
    color: []const u8 = "#ffffff",

    /// Its color's four channels: sRGB red, green and blue, then alpha. `validate` refuses a color it
    /// cannot read.
    pub fn readColor(self: Shape) [4]u8 {
        return parseHexColor(self.color) orelse unreachable;
    }

    /// Refuses a shape that is not whole: a number not finite, a length or an overlap below 0 or a span
    /// not above it, a width not above 0, a roundness not from 0 to 1 or on an ellipse, and a color that
    /// is not `#rrggbb` or `#rrggbbaa` — what `Rig.validate` refuses of a rig's shapes, for a shape a
    /// game hands a running rig.
    pub fn validate(self: Shape) ShapeError!void {
        try checkFinite(&.{ self.length, self.widths[0], self.widths[1], self.overlaps[0], self.overlaps[1] });
        if (self.length < 0 or self.overlaps[0] < 0 or self.overlaps[1] < 0 or !(self.span() > 0)) return error.RigShapeLengthInvalid;
        if (!(self.widths[0] > 0 and self.widths[1] > 0)) return error.RigShapeWidthInvalid;
        if (self.roundness) |roundness| {
            if (self.kind == .ellipse) return error.RigShapeRoundnessUnused;
            // Not finite is outside 0 to 1 too: NaN compares false.
            if (!(roundness >= 0 and roundness <= 1)) return error.RigShapeRoundnessInvalid;
        }
        if (parseHexColor(self.color) == null) return error.RigShapeColorInvalid;
    }

    /// From where it starts before the head to where it ends past the tail, in the rig's pixels.
    pub fn span(self: Shape) f32 {
        return self.overlaps[0] + self.length + self.overlaps[1];
    }
};

pub const ShapeKind = enum {
    /// A box with its corners rounded by `Shape.roundness` — a capsule fully round, a rectangle square.
    rounded,
    /// An ellipse filling the span and its width, egg-shaped when it tapers: its half-width at each
    /// point along it the ellipse's, of the width there.
    ellipse,
};

/// `#rrggbb` or `#rrggbbaa` as four bytes, alpha 255 when it is left out; none for other text.
fn parseHexColor(text: []const u8) ?[4]u8 {
    if (text.len != 7 and text.len != 9) return null;
    if (text[0] != '#') return null;
    var channels: [4]u8 = .{ 0, 0, 0, 255 };
    var index: usize = 0;
    while (1 + index * 2 < text.len) : (index += 1) {
        channels[index] = std.fmt.parseInt(u8, text[1 + index * 2 ..][0..2], 16) catch return null;
    }
    return channels;
}

/// A part's sprite as triangles. Its vertices are given by `vertices` and `triangles` together or by
/// `grid` alone. Weighted by `weights` or `skin`, or by neither, when it follows the bone of the slot
/// showing it, placed by its attachment's placement as a quad is.
pub const Mesh = struct {
    /// Each vertex's place on the sprite's image, in its pixels from the untrimmed sprite's top-left,
    /// y down.
    vertices: ?[]const [2]f32 = null,
    /// Three indices into `vertices` each, facing either way.
    triangles: ?[]const [3]u32 = null,
    /// The sprite covered whole by a grid of cells: `(columns + 1) * (rows + 1)` vertices, row by row
    /// from the top-left, each cell two triangles.
    grid: ?Grid = null,
    /// A weighted mesh's bone, the one it is laid out on at rest: its attachment's placement is relative
    /// to this bone's rest. Only a weighted mesh names one.
    bone: ?[]const u8 = null,
    /// Per vertex, the bones it follows and how much — from one to `max_weights`, summing to 1.
    weights: ?[]const []const Weight = null,
    /// The bones the vertices follow, each weighted by how near it is at rest (`Skin`).
    skin: ?Skin = null,

    /// Whether bones other than its slot's move it.
    pub fn isWeighted(self: Mesh) bool {
        return self.weights != null or self.skin != null;
    }

    /// How many vertices it has.
    pub fn vertexCount(self: Mesh) usize {
        if (self.grid) |grid| return (@as(usize, grid.columns) + 1) * (@as(usize, grid.rows) + 1);
        return if (self.vertices) |vertices| vertices.len else 0;
    }
};

pub const Grid = struct {
    columns: u16,
    rows: u16,
};

pub const Weight = struct {
    bone: []const u8,
    weight: f32,
};

/// Weights worked out at the rig's rest: each vertex weighted to each listed bone by the inverse square
/// of its distance from the bone — the segment from the bone's origin along its x axis by its length —
/// the `max_weights` nearest kept and their weights scaled to sum to 1. A vertex on a bone is that
/// bone's alone.
pub const Skin = struct {
    bones: []const []const u8,
};

/// The most bones one vertex follows.
pub const max_weights = 4;
/// The most vertices a mesh has: its triangles index them in 16 bits.
pub const max_mesh_vertices = 1 << 16;
/// How far from 1 a vertex's weights may sum.
pub const weight_sum_tolerance = 1e-3;

pub const Point = struct {
    name: []const u8,
    x: f32 = 0,
    y: f32 = 0,
    rotation: f32 = 0,
};

/// What moves bones toward where another says, after clips and the game have posed them: exactly one
/// of `transform` and `ik`. Applied in file order, each reading the bones as the ones before it left
/// them.
pub const Constraint = struct {
    name: []const u8,
    transform: ?Transform = null,
    ik: ?Ik = null,

    pub const Kind = enum { transform, ik };

    /// Which kind it is: `validate` refuses a constraint of neither or both.
    pub fn kind(self: Constraint) Kind {
        std.debug.assert((self.transform == null) != (self.ik == null));
        return if (self.transform != null) .transform else .ik;
    }

    /// A bone eased toward another's transform, channel by channel, each by its mix from 0 (none) to 1
    /// (all the way): `c += mix * ((target.c + offset.c) - c)`, a rotation the short way round. In
    /// `local` space on the two bones' transforms relative to their parents; in `world` space on their
    /// world transforms, the bone's own then set from its parent's so it lands there.
    pub const Transform = struct {
        /// The bone it moves.
        bone: []const u8,
        /// The bone it moves it toward.
        target: []const u8,
        space: Space = .local,
        /// The rotation's mix.
        rotate: f32 = 0,
        /// The mix of x and y.
        translate: f32 = 0,
        /// The mix of `scale_x` and `scale_y`.
        scale: f32 = 0,
        /// The mix of `shear_y`; `shear_x` is left as it is.
        shear: f32 = 0,
        /// Added to the target's values before the bone is eased toward them.
        offset: Offset = .{},
    };

    pub const Space = enum {
        /// Each bone's transform relative to its parent.
        local,
        /// Each bone's transform in the rig, decomposed into position, rotation, scale and shear. The bone
        /// moved must inherit `normal`.
        world,
    };

    /// What a transform constraint adds to its target's values: degrees and the rig's pixels, a scale
    /// added to the target's.
    pub const Offset = struct {
        rotation: f32 = 0,
        x: f32 = 0,
        y: f32 = 0,
        scale_x: f32 = 0,
        scale_y: f32 = 0,
        shear_y: f32 = 0,
    };

    /// One bone turned so its x axis points at a target, or a chain of two — a bone and its child —
    /// bent so the child's end, `length` along it, reaches the target, each eased by `mix`.
    pub const Ik = struct {
        /// One bone, or a parent and its direct child, in that order.
        bones: []const []const u8,
        /// The bone it reaches for; none reaches only a target the game sets.
        target: ?[]const u8 = null,
        bend: Bend = .positive,
        /// From 0 (the bones as posed) to 1 (reaching the target).
        mix: f32 = 1,
        /// Whether the bones stretch along themselves to reach a target past their length, rather than
        /// pointing straight at it: one bone by its x scale, a chain by its parent's x scale, the child
        /// with it.
        stretch: bool = false,
        /// Whether the bones shorten along themselves to land on a target nearer than they reach as
        /// posed, rather than bending further. One bone is aimed and shortened by its x scale. A chain
        /// keeps the bend its clip and the game posed and shortens both bones alike — its joint and end
        /// drawn to its start by one factor, each bone as long across as it was — so a chain posed
        /// straight stays straight, the parent turned onto the line to the target; past its posed
        /// reach it bends as without. A leg seen from in front bending its knee toward the camera,
        /// which on screen is a straight leg growing shorter. With `stretch` too the end lands on any
        /// target. A softness eases the distance first and the chain shortens to what it eased to.
        compress: bool = false,
        /// How far short of its full length, in the rig's pixels, a chain starts easing toward straight,
        /// so it never snaps straight as the target moves away. 0 straightens only at full reach.
        softness: f32 = 0,
    };

    /// Which way a two-bone chain bends.
    pub const Bend = enum {
        /// Counterclockwise: the joint to the left of the line from the chain's start to the target.
        positive,
        /// Clockwise: the joint to its right.
        negative,
    };
};

/// Slots drawn as one silhouette, outlined and shaded together, in the rig's draw order.
pub const Group = struct {
    name: []const u8,
    /// What its lengths are in: widths, offsets and distances alike.
    unit: Unit = .rig_pixels,
    /// The direction toward the light, in degrees counterclockwise from +x in `light_space`: what its
    /// shade and its slots' shadows fall away from.
    light: f32 = 135,
    /// What `light` is a direction in.
    light_space: LightSpace = .world,
    /// A line around the group's whole silhouette; none draws no outline.
    outline: ?Outline = null,
    /// The silhouette darkened where it is not the silhouette moved toward the light — its rim on the
    /// side away from the light; none shades nothing.
    shade: ?Shade = null,
    /// A line drawn on an earlier slot of the group where a later one lies within its width; none
    /// draws no inner edge.
    inner_edge: ?InnerEdge = null,
    /// Its slots and what each adds: from one to `max_group_slots`, in any order — the rig's draw order
    /// decides theirs.
    slots: []const GroupSlot,
};

/// What a group's light is a direction in.
pub const LightSpace = enum {
    /// The world's: a figure turned or mirrored keeps its light where the scene's is.
    world,
    /// The rig's own frame, before its placement: a figure turned or mirrored turns its light with it,
    /// so art drawn for one side and flipped is lit from the side it was drawn lit from.
    figure,
};

/// What a group's lengths are in.
pub const Unit = enum {
    /// The rig's own pixels, `pixels_per_unit` to a world unit: scaled with the figure and the camera's
    /// zoom, as its art is.
    rig_pixels,
    /// The screen's points: the same on screen at any zoom, a point a pixel on a display at a scale of 1.
    points,
};

/// A group's outline: drawn outside the silhouette, `width` out from it. The engine draws every width
/// and offset of a group at most eight of the screen's pixels, however far it is zoomed in.
pub const Outline = struct {
    width: f32,
    /// Linear RGBA.
    color: [4]f32 = .{ 0, 0, 0, 1 },
};

/// A group's shade: the silhouette less itself moved `offset` toward the light, darkened.
pub const Shade = struct {
    offset: f32,
    /// How much darker the shaded rim is, from 0 (not at all) to 1 (black).
    darkness: f32 = 0.3,
};

/// A group's inner edge: a line `width` wide on an earlier slot along a later slot lying over it.
pub const InnerEdge = struct {
    width: f32,
    /// Linear RGBA; its alpha says how much of the slot under it it covers.
    color: [4]f32 = .{ 0, 0, 0, 1 },
};

/// A slot of a group, and what it adds to the group's look.
pub const GroupSlot = struct {
    slot: []const u8,
    /// Whether it draws the group's inner edge on the earlier slots it lies over; false draws none.
    edge: bool = true,
    /// Its color multiplied by this: below 1 darker — a far limb — above it lighter.
    tone: f32 = 1,
    /// The tone faded in from a bone: none of it at the bone's origin, all of it `distance` away and
    /// beyond — so a far arm darkens away from its shoulder with no step at the joint. None tones the
    /// slot whole.
    tone_gradient: ?Gradient = null,
    /// Its inner edge faded by how far it is from a bone's origin: none within `near`, all of it from
    /// `far` on — so a limb's edge over the body vanishes at its shoulder or hip. None draws it whole.
    edge_fade: ?Fade = null,
    /// Its shadow on the group's earlier slots: its silhouette moved `offset` away from the light,
    /// darkened. None casts none.
    shadow: ?Shadow = null,
};

pub const Gradient = struct {
    bone: []const u8,
    /// Above 0.
    distance: f32,
};

pub const Fade = struct {
    bone: []const u8,
    near: f32 = 0,
    /// At least `near`.
    far: f32,
};

pub const Shadow = struct {
    offset: f32,
    /// From 0 to 1, as a shade's.
    darkness: f32 = 0.3,
};

/// A named set of bones a clip layer is limited to: only what the layer's clip keys of these bones, and
/// of the slots on them, is applied.
pub const Mask = struct {
    name: []const u8,
    /// From one entry on, each naming a different bone.
    bones: []const MaskBone,
};

/// A bone of a mask.
pub const MaskBone = struct {
    bone: []const u8,
    /// Whether every bone under it, at any depth, is in the mask too.
    children: bool = false,
};

/// The most slots one group holds: a renderer tells them apart in a byte.
pub const max_group_slots = 255;
/// The most groups one rig holds: a renderer tells them apart in a byte.
pub const max_groups = 256;

pixels_per_unit: f32 = 100,
bones: []const Bone,
slots: []const Slot = &.{},
attachments: []const Attachment = &.{},
constraints: []const Constraint = &.{},
groups: []const Group = &.{},
masks: []const Mask = &.{},

/// What `validate` refuses.
pub const ValidateError = error{
    RigPixelsPerUnitInvalid,
    RigBonesEmpty,
    RigNameEmpty,
    RigNameNotUtf8,
    RigBoneRepeated,
    RigBoneParentMissing,
    RigSlotRepeated,
    RigSlotBoneMissing,
    RigSlotAttachmentMissing,
    RigAttachmentRepeated,
    RigAttachmentAtlasNotUuid,
    /// An attachment that is neither a sprite — an atlas and a sprite name — nor a shape, or both.
    RigAttachmentKindInvalid,
    /// A shape's length or overlap below 0, or its span — the length and both overlaps — not above it.
    RigShapeLengthInvalid,
    /// A shape's width not above 0.
    RigShapeWidthInvalid,
    /// A roundness not from 0 to 1.
    RigShapeRoundnessInvalid,
    /// A roundness on an ellipse, whose outline it would not change.
    RigShapeRoundnessUnused,
    /// A color that is not `#rrggbb` or `#rrggbbaa`.
    RigShapeColorInvalid,
    /// A shape with a mesh: a mesh is a sprite's triangles.
    RigShapeMeshUnsupported,
    RigPointRepeated,
    RigValueNotFinite,
    /// Neither vertices with triangles nor a grid, both, or vertices without triangles or triangles
    /// without vertices.
    RigMeshShapeInvalid,
    /// Vertices and triangles, but no vertex or no triangle.
    RigMeshEmpty,
    /// A grid of no columns or no rows.
    RigMeshGridEmpty,
    /// More vertices than `max_mesh_vertices`.
    RigMeshVertexCountUnsupported,
    /// A triangle naming a vertex past the mesh's.
    RigMeshTriangleOutOfRange,
    /// Both `weights` and `skin`.
    RigMeshWeightingInvalid,
    /// A weighted mesh naming no bone of the rig to be laid out on.
    RigMeshBoneMissing,
    /// A bone named by a mesh weighted by none, which its slot's bone moves.
    RigMeshBoneUnused,
    /// Weights for another number of vertices than the mesh's.
    RigMeshWeightsMiscounted,
    /// A vertex following no bone, or more than `max_weights`.
    RigMeshWeightCountInvalid,
    /// A weight's or a skin's bone not of the rig.
    RigMeshWeightBoneMissing,
    /// A vertex's weights, or a skin, naming one bone twice.
    RigMeshWeightBoneRepeated,
    /// A vertex's weights not each from 0 to 1 and summing to 1 within `weight_sum_tolerance`.
    RigMeshWeightsUnnormalized,
    /// A skin of no bone.
    RigMeshSkinEmpty,
    /// Two constraints of one name.
    RigConstraintRepeated,
    /// A constraint of neither kind, or of both.
    RigConstraintKindInvalid,
    /// A constraint moving a bone the rig lacks.
    RigConstraintBoneMissing,
    /// A constraint's target naming a bone the rig lacks.
    RigConstraintTargetMissing,
    /// A mix not from 0 to 1.
    RigConstraintMixInvalid,
    /// An ik constraint of no bone, or of more than two.
    RigConstraintIkBoneCountInvalid,
    /// An ik constraint's second bone not a child of its first.
    RigConstraintIkChainInvalid,
    /// An ik constraint's softness below 0.
    RigConstraintSoftnessInvalid,
    /// A world-space transform constraint moving a bone that does not inherit `normal`, or an ik chain whose child does not.
    RigConstraintInheritUnsupported,
    /// A constraint's target a bone it moves, or under one: moving the bone would move its target.
    RigConstraintCycle,
    /// A constraint's target, or a bone above it, moved by a constraint after it: it would read its
    /// target before the target is where it ends up.
    RigConstraintOrderInvalid,
    /// A one-bone ik that is soft, or a chain both stretching and soft: what the solver does not do.
    RigConstraintIkOptionUnsupported,
    /// More groups than `max_groups`.
    RigGroupCountUnsupported,
    /// Two groups of one name.
    RigGroupRepeated,
    /// A group of no slot.
    RigGroupEmpty,
    /// A group of more slots than `max_group_slots`.
    RigGroupSlotCountUnsupported,
    /// A group naming a slot the rig lacks.
    RigGroupSlotMissing,
    /// A slot in two groups, or twice in one.
    RigGroupSlotRepeated,
    /// A tone gradient or an edge fade naming a bone the rig lacks.
    RigGroupBoneMissing,
    /// A width, an offset or a distance below 0, or a tone gradient's distance not above it.
    RigGroupLengthInvalid,
    /// An edge fade whose `near` is past its `far`.
    RigGroupFadeInvalid,
    /// A darkness not from 0 to 1.
    RigGroupDarknessInvalid,
    /// A tone below 0.
    RigGroupToneInvalid,
    /// Two masks of one name.
    RigMaskRepeated,
    /// A mask of no bone.
    RigMaskEmpty,
    /// A mask naming a bone the rig lacks.
    RigMaskBoneMissing,
    /// A mask naming one bone twice.
    RigMaskBoneRepeated,
};

/// What `parse` fails with: the JSON, a file of another format or version, and `ValidateError`.
pub const ParseError = std.json.ParseError(std.json.Scanner) || std.json.ParseFromValueError || error{ RigFileUnrecognized, RigVersionUnsupported } || ValidateError;

/// A rig from its file. Every string and slice is owned by `allocator` — pass an arena. The envelope is
/// checked by name before the body's types: `error.RigFileUnrecognized` for another format,
/// `RigVersionUnsupported` for a version not from `oldest_format_version` to `format_version`, then
/// `validate`'s errors.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) ParseError!Rig {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
    var object = envelope.checkEnvelopeVersions(root, format_name, oldest_format_version, format_version) catch |err| return switch (err) {
        error.OtherFormat => error.RigFileUnrecognized,
        error.VersionUnsupported => error.RigVersionUnsupported,
    };
    _ = object.swapRemove("format");
    _ = object.swapRemove("version");
    const rig = try std.json.parseFromValueLeaky(Rig, allocator, .{ .object = object }, .{});
    try rig.validate();
    return rig;
}

/// Refuses a rig that is not whole: `pixels_per_unit` not positive and finite, no bone, a name empty or
/// not UTF-8, two bones, slots, attachments or points of one attachment of one name, a parent not
/// earlier among the bones, a slot on no bone or showing no attachment of the rig, an attachment neither
/// a sprite nor a shape or both, an atlas that is not a version-4 uuid, a number that is not finite, a
/// shape that is not whole (`RigShape…`), a mesh that is not whole (`ValidateError`'s
/// `RigMesh…` errors), a constraint that is not (`RigConstraint…`), a group that is not
/// (`RigGroup…`) and a mask that is not (`RigMask…`).
pub fn validate(self: Rig) ValidateError!void {
    if (!std.math.isFinite(self.pixels_per_unit) or self.pixels_per_unit <= 0) return error.RigPixelsPerUnitInvalid;
    if (self.bones.len == 0) return error.RigBonesEmpty;
    for (self.bones, 0..) |bone, index| {
        try checkName(bone.name);
        if (findName(Bone, self.bones[0..index], bone.name) != null) return error.RigBoneRepeated;
        if (bone.parent) |parent| {
            if (findName(Bone, self.bones[0..index], parent) == null) return error.RigBoneParentMissing;
        }
        try checkFinite(&.{ bone.length, bone.x, bone.y, bone.rotation, bone.scale_x, bone.scale_y, bone.shear_x, bone.shear_y });
    }
    for (self.attachments, 0..) |attachment, index| {
        try checkName(attachment.name);
        if (findName(Attachment, self.attachments[0..index], attachment.name) != null) return error.RigAttachmentRepeated;
        if (attachment.shape) |shape| {
            if (attachment.atlas != null or attachment.sprite != null) return error.RigAttachmentKindInvalid;
            if (attachment.mesh != null) return error.RigShapeMeshUnsupported;
            try shape.validate();
        } else {
            const atlas = attachment.atlas orelse return error.RigAttachmentKindInvalid;
            const sprite = attachment.sprite orelse return error.RigAttachmentKindInvalid;
            if (!isUuidText(atlas)) return error.RigAttachmentAtlasNotUuid;
            try checkName(sprite);
        }
        try checkFinite(&.{ attachment.x, attachment.y, attachment.rotation, attachment.scale_x, attachment.scale_y });
        for (attachment.points, 0..) |point, point_index| {
            try checkName(point.name);
            if (findName(Point, attachment.points[0..point_index], point.name) != null) return error.RigPointRepeated;
            try checkFinite(&.{ point.x, point.y, point.rotation });
        }
        if (attachment.mesh) |mesh| try self.validateMesh(mesh);
    }
    for (self.slots, 0..) |slot, index| {
        try checkName(slot.name);
        if (findName(Slot, self.slots[0..index], slot.name) != null) return error.RigSlotRepeated;
        if (self.findBone(slot.bone) == null) return error.RigSlotBoneMissing;
        if (slot.attachment) |attachment| {
            if (self.findAttachment(attachment) == null) return error.RigSlotAttachmentMissing;
        }
        try checkFinite(&slot.color);
    }
    for (self.constraints, 0..) |constraint, index| {
        try checkName(constraint.name);
        if (findName(Constraint, self.constraints[0..index], constraint.name) != null) return error.RigConstraintRepeated;
        try self.validateConstraint(constraint);
    }
    // Once every constraint is whole by itself: none reads a target a later one moves.
    for (self.constraints, 0..) |constraint, index| {
        const target = self.findConstraintTarget(constraint) orelse continue;
        for (self.constraints[index + 1 ..]) |later| {
            if (self.isReadMovedBy(constraint, target, later)) return error.RigConstraintOrderInvalid;
        }
    }
    if (self.groups.len > max_groups) return error.RigGroupCountUnsupported;
    for (self.groups, 0..) |group, index| {
        try checkName(group.name);
        if (findName(Group, self.groups[0..index], group.name) != null) return error.RigGroupRepeated;
        try self.validateGroup(group);
        // A slot is in one group at most: what draws it is that group's silhouette.
        for (group.slots, 0..) |member, member_index| {
            for (group.slots[0..member_index]) |earlier| if (std.mem.eql(u8, earlier.slot, member.slot)) return error.RigGroupSlotRepeated;
            for (self.groups[0..index]) |earlier_group| for (earlier_group.slots) |earlier| {
                if (std.mem.eql(u8, earlier.slot, member.slot)) return error.RigGroupSlotRepeated;
            };
        }
    }
    for (self.masks, 0..) |mask, index| {
        try checkName(mask.name);
        if (findName(Mask, self.masks[0..index], mask.name) != null) return error.RigMaskRepeated;
        if (mask.bones.len == 0) return error.RigMaskEmpty;
        for (mask.bones, 0..) |entry, entry_index| {
            if (self.findBone(entry.bone) == null) return error.RigMaskBoneMissing;
            for (mask.bones[0..entry_index]) |earlier| if (std.mem.eql(u8, earlier.bone, entry.bone)) return error.RigMaskBoneRepeated;
        }
    }
}

/// Whether `mask`, one of a whole rig's, holds the bone at `bone`: named by it, or under a bone it names
/// with `children`.
pub fn isInMask(self: Rig, mask: Mask, bone: usize) bool {
    for (mask.bones) |entry| if (std.mem.eql(u8, entry.bone, self.bones[bone].name)) return true;
    var at = self.bones[bone].parent;
    // Parents come earlier among the bones, so the walk up ends.
    while (at) |parent| : (at = self.bones[self.findBone(parent).?].parent) {
        for (mask.bones) |entry| if (entry.children and std.mem.eql(u8, entry.bone, parent)) return true;
    }
    return false;
}

/// What `Shape.validate` refuses.
pub const ShapeError = error{ RigValueNotFinite, RigShapeLengthInvalid, RigShapeWidthInvalid, RigShapeRoundnessInvalid, RigShapeRoundnessUnused, RigShapeColorInvalid };

fn validateGroup(self: Rig, group: Group) ValidateError!void {
    if (group.slots.len == 0) return error.RigGroupEmpty;
    if (group.slots.len > max_group_slots) return error.RigGroupSlotCountUnsupported;
    try checkFinite(&.{group.light});
    if (group.outline) |outline| {
        try checkFinite(&outline.color);
        try checkLengths(&.{outline.width});
    }
    if (group.shade) |shade| {
        try checkLengths(&.{shade.offset});
        try checkDarkness(shade.darkness);
    }
    if (group.inner_edge) |edge| {
        try checkFinite(&edge.color);
        try checkLengths(&.{edge.width});
    }
    for (group.slots) |member| {
        if (self.findSlot(member.slot) == null) return error.RigGroupSlotMissing;
        try checkFinite(&.{member.tone});
        if (member.tone < 0) return error.RigGroupToneInvalid;
        if (member.tone_gradient) |gradient| {
            if (self.findBone(gradient.bone) == null) return error.RigGroupBoneMissing;
            try checkFinite(&.{gradient.distance});
            if (gradient.distance <= 0) return error.RigGroupLengthInvalid;
        }
        if (member.edge_fade) |fade| {
            if (self.findBone(fade.bone) == null) return error.RigGroupBoneMissing;
            try checkLengths(&.{ fade.near, fade.far });
            if (fade.near > fade.far) return error.RigGroupFadeInvalid;
        }
        if (member.shadow) |shadow| {
            try checkLengths(&.{shadow.offset});
            try checkDarkness(shadow.darkness);
        }
    }
}

fn checkLengths(lengths: []const f32) error{ RigValueNotFinite, RigGroupLengthInvalid }!void {
    try checkFinite(lengths);
    for (lengths) |length| if (length < 0) return error.RigGroupLengthInvalid;
}

fn checkDarkness(darkness: f32) error{RigGroupDarknessInvalid}!void {
    // Not finite is outside 0 to 1 too: NaN compares false.
    if (!(darkness >= 0 and darkness <= 1)) return error.RigGroupDarknessInvalid;
}

fn validateConstraint(self: Rig, constraint: Constraint) ValidateError!void {
    if ((constraint.transform == null) == (constraint.ik == null)) return error.RigConstraintKindInvalid;
    if (constraint.transform) |transform| {
        const bone = self.findBone(transform.bone) orelse return error.RigConstraintBoneMissing;
        _ = self.findBone(transform.target) orelse return error.RigConstraintTargetMissing;
        try checkMixes(&.{ transform.rotate, transform.translate, transform.scale, transform.shear });
        const offset = transform.offset;
        try checkFinite(&.{ offset.rotation, offset.x, offset.y, offset.scale_x, offset.scale_y, offset.shear_y });
        if (transform.space == .world and self.bones[bone].inherit != .normal) return error.RigConstraintInheritUnsupported;
    }
    if (constraint.ik) |ik| {
        if (ik.bones.len == 0 or ik.bones.len > 2) return error.RigConstraintIkBoneCountInvalid;
        for (ik.bones) |bone| _ = self.findBone(bone) orelse return error.RigConstraintBoneMissing;
        if (ik.bones.len == 2) {
            const parent = self.bones[self.findBone(ik.bones[1]).?].parent orelse return error.RigConstraintIkChainInvalid;
            if (!std.mem.eql(u8, parent, ik.bones[0])) return error.RigConstraintIkChainInvalid;
            // The chain is bent in the frame its child takes whole from its parent.
            if (self.bones[self.findBone(ik.bones[1]).?].inherit != .normal) return error.RigConstraintInheritUnsupported;
        }
        if (ik.target) |target| _ = self.findBone(target) orelse return error.RigConstraintTargetMissing;
        try checkMixes(&.{ik.mix});
        try checkFinite(&.{ik.softness});
        if (ik.softness < 0) return error.RigConstraintSoftnessInvalid;
        // A softness is a chain's, and a stretching chain is not soft: the solver would drop what it
        // cannot honor, so the file may not say it.
        if (ik.bones.len == 1 and ik.softness > 0) return error.RigConstraintIkOptionUnsupported;
        if (ik.stretch and ik.softness > 0) return error.RigConstraintIkOptionUnsupported;
    }
    if (self.findConstraintTarget(constraint)) |target| {
        if (self.isReadMovedBy(constraint, target, constraint)) return error.RigConstraintCycle;
    }
}

/// Whether what `reader` reads of its target `target` is changed by `mover`: a local-space transform
/// constraint reads the target's own transform, which only setting that bone changes; every other
/// constraint reads its target's place in the rig, which moving any bone above it changes too.
fn isReadMovedBy(self: Rig, reader: Constraint, target: usize, mover: Constraint) bool {
    const reads_local = if (reader.transform) |transform| transform.space == .local else false;
    if (!reads_local) return self.isMovedBy(target, mover);
    return switch (mover.kind()) {
        .transform => self.findBone(mover.transform.?.bone).? == target,
        .ik => for (mover.ik.?.bones) |bone| {
            if (self.findBone(bone).? == target) break true;
        } else false,
    };
}

/// The index of a whole constraint's target bone; none for an ik constraint reaching only for a target
/// the game sets.
fn findConstraintTarget(self: Rig, constraint: Constraint) ?usize {
    return switch (constraint.kind()) {
        .transform => self.findBone(constraint.transform.?.target).?,
        .ik => self.findBone(constraint.ik.?.target orelse return null).?,
    };
}

/// Whether a whole constraint moves the bone `bone_index` — sets it, or a bone above it.
fn isMovedBy(self: Rig, bone_index: usize, constraint: Constraint) bool {
    // An ik chain's second bone is its first's child, so the first is above whatever the second is.
    const moved = switch (constraint.kind()) {
        .transform => constraint.transform.?.bone,
        .ik => constraint.ik.?.bones[0],
    };
    const moved_index = self.findBone(moved).?;
    var at: ?usize = bone_index;
    // Parents come earlier among the bones, so the walk up ends.
    while (at) |index| : (at = if (self.bones[index].parent) |parent| self.findBone(parent).? else null) {
        if (index == moved_index) return true;
    }
    return false;
}

fn checkMixes(mixes: []const f32) error{RigConstraintMixInvalid}!void {
    // Not finite is outside 0 to 1 too: NaN compares false.
    for (mixes) |mix| if (!(mix >= 0 and mix <= 1)) return error.RigConstraintMixInvalid;
}

fn validateMesh(self: Rig, mesh: Mesh) ValidateError!void {
    if (mesh.grid) |grid| {
        if (mesh.vertices != null or mesh.triangles != null) return error.RigMeshShapeInvalid;
        if (grid.columns == 0 or grid.rows == 0) return error.RigMeshGridEmpty;
    } else {
        const vertices = mesh.vertices orelse return error.RigMeshShapeInvalid;
        const triangles = mesh.triangles orelse return error.RigMeshShapeInvalid;
        if (vertices.len == 0 or triangles.len == 0) return error.RigMeshEmpty;
        for (vertices) |vertex| try checkFinite(&vertex);
    }
    const count = mesh.vertexCount();
    if (count > max_mesh_vertices) return error.RigMeshVertexCountUnsupported;
    if (mesh.triangles) |triangles| for (triangles) |triangle| for (triangle) |index| {
        if (index >= count) return error.RigMeshTriangleOutOfRange;
    };
    if (!mesh.isWeighted()) {
        if (mesh.bone != null) return error.RigMeshBoneUnused;
        return;
    }
    if (mesh.weights != null and mesh.skin != null) return error.RigMeshWeightingInvalid;
    if (self.findBone(mesh.bone orelse return error.RigMeshBoneMissing) == null) return error.RigMeshBoneMissing;
    if (mesh.skin) |skin| {
        if (skin.bones.len == 0) return error.RigMeshSkinEmpty;
        for (skin.bones, 0..) |bone, index| {
            if (self.findBone(bone) == null) return error.RigMeshWeightBoneMissing;
            for (skin.bones[0..index]) |earlier| if (std.mem.eql(u8, earlier, bone)) return error.RigMeshWeightBoneRepeated;
        }
    }
    if (mesh.weights) |weights| {
        if (weights.len != count) return error.RigMeshWeightsMiscounted;
        for (weights) |vertex| {
            if (vertex.len == 0 or vertex.len > max_weights) return error.RigMeshWeightCountInvalid;
            var sum: f32 = 0;
            for (vertex, 0..) |weight, index| {
                if (self.findBone(weight.bone) == null) return error.RigMeshWeightBoneMissing;
                for (vertex[0..index]) |earlier| if (std.mem.eql(u8, earlier.bone, weight.bone)) return error.RigMeshWeightBoneRepeated;
                try checkFinite(&.{weight.weight});
                if (weight.weight < 0 or weight.weight > 1) return error.RigMeshWeightsUnnormalized;
                sum += weight.weight;
            }
            if (@abs(sum - 1) > weight_sum_tolerance) return error.RigMeshWeightsUnnormalized;
        }
    }
}

/// The index of the bone named `name`.
pub fn findBone(self: Rig, name: []const u8) ?usize {
    return findName(Bone, self.bones, name);
}

/// The index of the slot named `name`.
pub fn findSlot(self: Rig, name: []const u8) ?usize {
    return findName(Slot, self.slots, name);
}

/// The index of the attachment named `name`.
pub fn findAttachment(self: Rig, name: []const u8) ?usize {
    return findName(Attachment, self.attachments, name);
}

/// The index of the group named `name`.
pub fn findGroup(self: Rig, name: []const u8) ?usize {
    return findName(Group, self.groups, name);
}

/// The index of the mask named `name`.
pub fn findMask(self: Rig, name: []const u8) ?usize {
    return findName(Mask, self.masks, name);
}

/// The index of the constraint named `name`.
pub fn findConstraint(self: Rig, name: []const u8) ?usize {
    return findName(Constraint, self.constraints, name);
}

fn findName(comptime T: type, items: []const T, name: []const u8) ?usize {
    for (items, 0..) |item, index| if (std.mem.eql(u8, item.name, name)) return index;
    return null;
}

/// A name is text, matched by name and written into generated code: JSON cannot hold it otherwise.
pub fn checkName(name: []const u8) error{ RigNameEmpty, RigNameNotUtf8 }!void {
    if (name.len == 0) return error.RigNameEmpty;
    if (!std.unicode.utf8ValidateSlice(name)) return error.RigNameNotUtf8;
}

fn checkFinite(values: []const f32) error{RigValueNotFinite}!void {
    for (values) |value| if (!std.math.isFinite(value)) return error.RigValueNotFinite;
}

/// The file, in the shape `parse` reads, at `format_version`: one bone, slot, part, constraint, group
/// or mask per line, each field its declaration's order and left out where it holds its default, a list
/// left out where it is empty — `bones` and `pixels_per_unit` always there. So a rig written and read
/// back writes the same bytes, and a change to one bone is a one-line diff. Writes what it is handed,
/// checked or not: `validate` is the caller's. Does not flush.
pub fn write(self: Rig, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.print("{{\n  \"format\": \"{s}\",\n  \"version\": {d},\n  \"pixels_per_unit\": ", .{ format_name, format_version });
    try writeNumber(writer, self.pixels_per_unit);
    try writeList(Bone, writer, "bones", self.bones, true);
    try writeList(Slot, writer, "slots", self.slots, false);
    try writeList(Attachment, writer, "attachments", self.attachments, false);
    try writeList(Constraint, writer, "constraints", self.constraints, false);
    try writeList(Group, writer, "groups", self.groups, false);
    try writeList(Mask, writer, "masks", self.masks, false);
    try writer.writeAll("\n}\n");
}

/// `items` as `"name": [` and one per line, or nothing for none unless `always`.
fn writeList(comptime T: type, writer: *std.Io.Writer, comptime name: []const u8, items: []const T, always: bool) std.Io.Writer.Error!void {
    if (items.len == 0 and !always) return;
    try writer.writeAll(",\n  \"" ++ name ++ "\": [");
    for (items, 0..) |item, index| {
        try writer.writeAll(if (index == 0) "\n    " else ",\n    ");
        try writeValue(T, writer, item);
    }
    try writer.writeAll(if (items.len == 0) "]" else "\n  ]");
}

/// `value` as JSON on one line: a struct's fields in order, each holding its default left out.
fn writeValue(comptime T: type, writer: *std.Io.Writer, value: T) std.Io.Writer.Error!void {
    switch (@typeInfo(T)) {
        .@"struct" => |info| {
            try writer.writeAll("{");
            var first = true;
            inline for (info.field_names, info.field_types, info.field_attrs) |name, Field, attrs| {
                const held = @field(value, name);
                const skip = if (comptime attrs.defaultValue(Field)) |default| isSame(Field, held, default) else false;
                if (!skip) {
                    try writer.writeAll(if (first) " \"" ++ name ++ "\": " else ", \"" ++ name ++ "\": ");
                    first = false;
                    try writeValue(Field, writer, held);
                }
            }
            try writer.writeAll(if (first) "}" else " }");
        },
        .optional => |info| if (value) |payload| try writeValue(info.child, writer, payload) else try writer.writeAll("null"),
        .pointer => |info| if (info.child == u8) {
            try std.json.Stringify.encodeJsonString(value, .{}, writer);
        } else {
            try writer.writeAll("[");
            for (value, 0..) |item, index| {
                if (index > 0) try writer.writeAll(", ");
                try writeValue(info.child, writer, item);
            }
            try writer.writeAll("]");
        },
        .array => |info| {
            try writer.writeAll("[");
            for (value, 0..) |item, index| {
                if (index > 0) try writer.writeAll(", ");
                try writeValue(info.child, writer, item);
            }
            try writer.writeAll("]");
        },
        .float => try writeNumber(writer, value),
        .int => try writer.print("{d}", .{value}),
        .bool => try writer.writeAll(if (value) "true" else "false"),
        .@"enum" => try writer.print("\"{t}\"", .{value}),
        else => @compileError("a rig holds no " ++ @typeName(T)),
    }
}

/// The shortest decimal that reads back as `value`, which JSON's number is.
fn writeNumber(writer: *std.Io.Writer, value: f32) std.Io.Writer.Error!void {
    try writer.print("{d}", .{value});
}

/// Whether `a` and `b` say the same: text by its bytes, lists by their items, structs by their fields.
fn isSame(comptime T: type, a: T, b: T) bool {
    return switch (@typeInfo(T)) {
        .@"struct" => |info| inline for (info.field_names, info.field_types) |name, Field| {
            if (!isSame(Field, @field(a, name), @field(b, name))) break false;
        } else true,
        .optional => |info| if (a) |x| (if (b) |y| isSame(info.child, x, y) else false) else b == null,
        .pointer => |info| a.len == b.len and for (a, b) |x, y| {
            if (!isSame(info.child, x, y)) break false;
        } else true,
        .array => |info| for (a, b) |x, y| {
            if (!isSame(info.child, x, y)) break false;
        } else true,
        else => a == b,
    };
}

/// A copy owning every slice and string it holds, in `allocator` — pass an arena, as to `parse`: the
/// copy is many allocations with no `deinit`. What a tool editing a rig keeps of it while the file it
/// was read from is freed.
pub fn clone(self: Rig, allocator: std.mem.Allocator) std.mem.Allocator.Error!Rig {
    return cloneValue(Rig, allocator, self);
}

fn cloneValue(comptime T: type, allocator: std.mem.Allocator, value: T) std.mem.Allocator.Error!T {
    switch (@typeInfo(T)) {
        .@"struct" => |info| {
            var copy: T = value;
            inline for (info.field_names, info.field_types) |name, Field| @field(copy, name) = try cloneValue(Field, allocator, @field(value, name));
            return copy;
        },
        .optional => |info| return if (value) |payload| try cloneValue(info.child, allocator, payload) else null,
        .pointer => |info| {
            const items = try allocator.alloc(info.child, value.len);
            for (items, value) |*item, held| item.* = try cloneValue(info.child, allocator, held);
            return items;
        },
        else => return value,
    }
}

const test_atlas = "00000000-0000-4000-8000-000000000001";

test "a rig is read with its defaults, its bones' parents earlier, its slots and parts by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try parse(arena.allocator(),
        \\{"format": "egg9.rig", "version": 1, "pixels_per_unit": 32,
        \\ "bones": [{"name": "root"}, {"name": "arm", "parent": "root", "x": 4, "rotation": 90, "scale_x": 2, "shear_y": 10, "inherit": "no_scale"}],
        \\ "slots": [{"name": "hand", "bone": "arm", "attachment": "sword"}, {"name": "empty", "bone": "root"}],
        \\ "attachments": [{"name": "sword", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "sword", "points": [{"name": "tip", "x": 12}]}]}
    );
    try std.testing.expectEqual(@as(f32, 32), rig.pixels_per_unit);
    try std.testing.expectEqual(@as(usize, 2), rig.bones.len);
    try std.testing.expectEqualStrings("root", rig.bones[1].parent.?);
    try std.testing.expectEqual(@as(f32, 2), rig.bones[1].scale_x);
    try std.testing.expectEqual(@as(f32, 1), rig.bones[1].scale_y);
    try std.testing.expectEqual(Inherit.no_scale, rig.bones[1].inherit);
    try std.testing.expectEqual(@as(?usize, 0), rig.findAttachment(rig.slots[0].attachment.?));
    try std.testing.expectEqual(@as(?[]const u8, null), rig.slots[1].attachment);
    try std.testing.expectEqual(@as(f32, 12), rig.attachments[0].points[0].x);
    try std.testing.expectEqual(@as(?usize, 1), rig.findSlot("empty"));
}

test "a rig that is not whole is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const Case = struct { error_name: anyerror, json: []const u8 };
    const cases = [_]Case{
        .{ .error_name = error.RigFileUnrecognized, .json = "{\"format\": \"egg9.tilemap\", \"version\": 1}" },
        .{ .error_name = error.RigVersionUnsupported, .json = "{\"format\": \"egg9.rig\", \"version\": 9, \"bones\": []}" },
        .{ .error_name = error.RigVersionUnsupported, .json = "{\"format\": \"egg9.rig\", \"version\": 0, \"bones\": []}" },
        .{ .error_name = error.RigBonesEmpty, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": []}" },
        .{ .error_name = error.RigPixelsPerUnitInvalid, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"pixels_per_unit\": 0, \"bones\": [{\"name\": \"a\"}]}" },
        .{ .error_name = error.RigNameEmpty, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"\"}]}" },
        .{ .error_name = error.RigBoneRepeated, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\"}, {\"name\": \"a\"}]}" },
        // A parent named later is refused as missing: parents come first.
        .{ .error_name = error.RigBoneParentMissing, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\", \"parent\": \"b\"}, {\"name\": \"b\"}]}" },
        .{ .error_name = error.RigSlotBoneMissing, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\"}], \"slots\": [{\"name\": \"s\", \"bone\": \"b\"}]}" },
        .{ .error_name = error.RigSlotAttachmentMissing, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\"}], \"slots\": [{\"name\": \"s\", \"bone\": \"a\", \"attachment\": \"x\"}]}" },
        .{ .error_name = error.RigSlotRepeated, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\"}], \"slots\": [{\"name\": \"s\", \"bone\": \"a\"}, {\"name\": \"s\", \"bone\": \"a\"}]}" },
        .{ .error_name = error.RigAttachmentAtlasNotUuid, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\"}], \"attachments\": [{\"name\": \"x\", \"atlas\": \"atlas\", \"sprite\": \"x\"}]}" },
        .{ .error_name = error.RigPointRepeated, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\"}], \"attachments\": [{\"name\": \"x\", \"atlas\": \"" ++ test_atlas ++ "\", \"sprite\": \"x\", \"points\": [{\"name\": \"p\"}, {\"name\": \"p\"}]}]}" },
        .{ .error_name = error.RigAttachmentRepeated, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\"}], \"attachments\": [{\"name\": \"x\", \"atlas\": \"" ++ test_atlas ++ "\", \"sprite\": \"x\"}, {\"name\": \"x\", \"atlas\": \"" ++ test_atlas ++ "\", \"sprite\": \"y\"}]}" },
        .{ .error_name = error.UnknownField, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\", \"angle\": 3}]}" },
    };
    for (cases) |case| {
        const result = parse(allocator, case.json);
        try std.testing.expectError(@as(ParseError, @errorCast(case.error_name)), result);
    }
    // A value no JSON number spells is caught too, when a rig is made in code.
    const bones = [_]Bone{.{ .name = "a", .rotation = std.math.inf(f32) }};
    try std.testing.expectError(error.RigValueNotFinite, (Rig{ .bones = &bones }).validate());
    const bad_name = [_]Bone{.{ .name = "\xff" }};
    try std.testing.expectError(error.RigNameNotUtf8, (Rig{ .bones = &bad_name }).validate());
}

test "a version-1 rig is read without meshes, a version-1 or 2 rig without constraints, any before 4 without groups, any before 5 lit in the world, any before 6 compressing nothing, any before 7 without masks and any before 8 without shapes" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const head = "\"bones\": [{\"name\": \"a\"}], \"attachments\": [{\"name\": \"x\", \"atlas\": \"" ++ test_atlas ++ "\", \"sprite\": \"x\"}]}";
    for ([_][]const u8{ "1", "2", "3", "4", "5", "6", "7", "8" }) |version| {
        const rig = try parse(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ "{\"format\": \"egg9.rig\", \"version\": ", version, ", ", head }));
        try std.testing.expectEqual(@as(?Mesh, null), rig.attachments[0].mesh);
        try std.testing.expectEqual(@as(usize, 0), rig.constraints.len);
        try std.testing.expectEqual(@as(usize, 0), rig.groups.len);
        try std.testing.expectEqual(@as(usize, 0), rig.masks.len);
        try std.testing.expectEqual(@as(?Shape, null), rig.attachments[0].shape);
    }
    const v4 = try parse(arena.allocator(), "{\"format\": \"egg9.rig\", \"version\": 4, \"bones\": [{\"name\": \"a\"}], \"slots\": [{\"name\": \"s\", \"bone\": \"a\"}], " ++
        "\"groups\": [{\"name\": \"g\", \"slots\": [{\"slot\": \"s\"}]}]}");
    try std.testing.expectEqual(LightSpace.world, v4.groups[0].light_space);
    try std.testing.expect(v4.groups[0].slots[0].edge);
    const v5 = try parse(arena.allocator(), "{\"format\": \"egg9.rig\", \"version\": 5, \"bones\": [{\"name\": \"a\", \"length\": 1}], " ++
        "\"constraints\": [{\"name\": \"c\", \"ik\": {\"bones\": [\"a\"]}}]}");
    try std.testing.expect(!v5.constraints[0].ik.?.compress);
    try std.testing.expect(!v5.constraints[0].ik.?.stretch);
}

/// The bones the constraint tests name: a chain `upper` → `lower` under `root`, a `helper` and a
/// `target` beside it, and a `cape` keeping upright.
const constraint_test_head = "{\"format\": \"egg9.rig\", \"version\": 3, \"bones\": [{\"name\": \"root\"}, " ++
    "{\"name\": \"upper\", \"parent\": \"root\", \"length\": 10}, {\"name\": \"lower\", \"parent\": \"upper\", \"x\": 10, \"length\": 10}, " ++
    "{\"name\": \"helper\", \"parent\": \"root\"}, {\"name\": \"target\", \"parent\": \"root\"}, " ++
    "{\"name\": \"cape\", \"parent\": \"root\", \"inherit\": \"no_rotation\"}], \"constraints\": ";

test "a rig's constraints are read with their defaults, each of one kind, and found by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    // The first two move `upper`, and the third reads `lower`, under it: a target the ones before it
    // moved, which is the order constraints are applied in.
    const rig = try parse(allocator, constraint_test_head ++
        \\[{"name": "follow", "transform": {"bone": "upper", "target": "target", "rotate": 0.5}},
        \\ {"name": "reach", "ik": {"bones": ["upper", "lower"], "target": "target", "bend": "negative", "mix": 0.75, "softness": 4}},
        \\ {"name": "elbow", "transform": {"bone": "helper", "target": "lower", "space": "world", "translate": 1, "scale": 0.25, "shear": 1,
        \\                                 "offset": {"rotation": 90, "x": 3, "y": -2, "scale_x": 0.5, "scale_y": 1, "shear_y": 10}}},
        \\ {"name": "point", "ik": {"bones": ["cape"]}},
        \\ {"name": "shorten", "ik": {"bones": ["helper"], "compress": true, "stretch": true}}]}
    );
    try std.testing.expectEqual(@as(usize, 5), rig.constraints.len);
    const follow = rig.constraints[0];
    try std.testing.expectEqual(Constraint.Kind.transform, follow.kind());
    try std.testing.expectEqual(Constraint.Space.local, follow.transform.?.space);
    try std.testing.expectEqual(@as(f32, 0.5), follow.transform.?.rotate);
    try std.testing.expectEqual(@as(f32, 0), follow.transform.?.translate);
    try std.testing.expectEqual(Constraint.Offset{}, follow.transform.?.offset);
    const elbow = rig.constraints[2].transform.?;
    try std.testing.expectEqual(Constraint.Space.world, elbow.space);
    try std.testing.expectEqual(Constraint.Offset{ .rotation = 90, .x = 3, .y = -2, .scale_x = 0.5, .scale_y = 1, .shear_y = 10 }, elbow.offset);
    const reach = rig.constraints[1];
    try std.testing.expectEqual(Constraint.Kind.ik, reach.kind());
    try std.testing.expectEqualStrings("lower", reach.ik.?.bones[1]);
    try std.testing.expectEqual(Constraint.Bend.negative, reach.ik.?.bend);
    try std.testing.expectEqual(@as(f32, 0.75), reach.ik.?.mix);
    try std.testing.expect(!reach.ik.?.stretch);
    try std.testing.expect(!reach.ik.?.compress);
    try std.testing.expectEqual(@as(f32, 4), reach.ik.?.softness);
    const point = rig.constraints[3].ik.?;
    try std.testing.expectEqual(@as(?[]const u8, null), point.target);
    try std.testing.expectEqual(Constraint.Bend.positive, point.bend);
    try std.testing.expectEqual(@as(f32, 1), point.mix);
    try std.testing.expect(!point.stretch);
    try std.testing.expect(!point.compress);
    try std.testing.expectEqual(@as(f32, 0), point.softness);
    // One bone compressing and stretching, as a chain may.
    const shorten = rig.constraints[4].ik.?;
    try std.testing.expect(shorten.compress and shorten.stretch);
    try std.testing.expectEqual(@as(?usize, 1), rig.findConstraint("reach"));
    try std.testing.expectEqual(@as(?usize, null), rig.findConstraint("grip"));
}

test "a constraint that is not whole is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const Case = struct { error_name: anyerror, constraints: []const u8 };
    const cases = [_]Case{
        .{ .error_name = error.RigNameEmpty, .constraints = "[{\"name\": \"\", \"ik\": {\"bones\": [\"upper\"]}}]" },
        .{ .error_name = error.RigConstraintRepeated, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"upper\"]}}, {\"name\": \"c\", \"ik\": {\"bones\": [\"cape\"]}}]" },
        .{ .error_name = error.RigConstraintKindInvalid, .constraints = "[{\"name\": \"c\"}]" },
        .{ .error_name = error.RigConstraintKindInvalid, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"upper\"]}, \"transform\": {\"bone\": \"helper\", \"target\": \"target\"}}]" },
        .{ .error_name = error.RigConstraintBoneMissing, .constraints = "[{\"name\": \"c\", \"transform\": {\"bone\": \"leg\", \"target\": \"target\"}}]" },
        .{ .error_name = error.RigConstraintBoneMissing, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"leg\"]}}]" },
        .{ .error_name = error.RigConstraintTargetMissing, .constraints = "[{\"name\": \"c\", \"transform\": {\"bone\": \"helper\", \"target\": \"leg\"}}]" },
        .{ .error_name = error.RigConstraintTargetMissing, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"upper\"], \"target\": \"leg\"}}]" },
        .{ .error_name = error.RigConstraintMixInvalid, .constraints = "[{\"name\": \"c\", \"transform\": {\"bone\": \"helper\", \"target\": \"target\", \"rotate\": 1.5}}]" },
        .{ .error_name = error.RigConstraintMixInvalid, .constraints = "[{\"name\": \"c\", \"transform\": {\"bone\": \"helper\", \"target\": \"target\", \"shear\": -0.1}}]" },
        .{ .error_name = error.RigConstraintMixInvalid, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"upper\"], \"mix\": 2}}]" },
        .{ .error_name = error.RigConstraintIkBoneCountInvalid, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": []}}]" },
        .{ .error_name = error.RigConstraintIkBoneCountInvalid, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"root\", \"upper\", \"lower\"]}}]" },
        // A sibling, the chain the wrong way round, and one bone twice: none a parent and its child.
        .{ .error_name = error.RigConstraintIkChainInvalid, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"upper\", \"helper\"]}}]" },
        .{ .error_name = error.RigConstraintIkChainInvalid, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"lower\", \"upper\"]}}]" },
        .{ .error_name = error.RigConstraintIkChainInvalid, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"upper\", \"upper\"]}}]" },
        // The child of a child is not a direct child.
        .{ .error_name = error.RigConstraintIkChainInvalid, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"root\", \"lower\"]}}]" },
        .{ .error_name = error.RigConstraintSoftnessInvalid, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"upper\", \"lower\"], \"softness\": -1}}]" },
        .{ .error_name = error.RigConstraintInheritUnsupported, .constraints = "[{\"name\": \"c\", \"transform\": {\"bone\": \"cape\", \"target\": \"target\", \"space\": \"world\"}}]" },
        // A chain whose child takes less than all of its parent.
        .{ .error_name = error.RigConstraintInheritUnsupported, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"root\", \"cape\"]}}]" },
        // A bone its own target, a target under the bone moved, and an ik's target under its chain.
        .{ .error_name = error.RigConstraintCycle, .constraints = "[{\"name\": \"c\", \"transform\": {\"bone\": \"helper\", \"target\": \"helper\"}}]" },
        .{ .error_name = error.RigConstraintCycle, .constraints = "[{\"name\": \"c\", \"transform\": {\"bone\": \"upper\", \"target\": \"lower\", \"space\": \"world\"}}]" },
        .{ .error_name = error.RigConstraintCycle, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"upper\", \"lower\"], \"target\": \"lower\"}}]" },
        .{ .error_name = error.RigConstraintCycle, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"upper\"], \"target\": \"lower\"}}]" },
        // A target a later constraint moves, and one under a bone a later constraint moves.
        .{ .error_name = error.RigConstraintOrderInvalid, .constraints = "[{\"name\": \"a\", \"transform\": {\"bone\": \"helper\", \"target\": \"target\"}}, {\"name\": \"b\", \"ik\": {\"bones\": [\"target\"], \"target\": \"upper\"}}]" },
        .{ .error_name = error.RigConstraintOrderInvalid, .constraints = "[{\"name\": \"a\", \"transform\": {\"bone\": \"helper\", \"target\": \"lower\", \"space\": \"world\"}}, {\"name\": \"b\", \"transform\": {\"bone\": \"upper\", \"target\": \"root\"}}]" },
        // A local-space reader's target set by a later constraint: what it reads changes after it.
        .{ .error_name = error.RigConstraintOrderInvalid, .constraints = "[{\"name\": \"a\", \"transform\": {\"bone\": \"helper\", \"target\": \"lower\"}}, {\"name\": \"b\", \"ik\": {\"bones\": [\"upper\", \"lower\"], \"target\": \"target\"}}]" },
        // The constraint moving the target not the next but one after it.
        .{ .error_name = error.RigConstraintOrderInvalid, .constraints = "[{\"name\": \"a\", \"transform\": {\"bone\": \"helper\", \"target\": \"target\"}}, {\"name\": \"b\", \"ik\": {\"bones\": [\"cape\"]}}, {\"name\": \"c\", \"ik\": {\"bones\": [\"target\"], \"target\": \"upper\"}}]" },
        .{ .error_name = error.RigConstraintIkOptionUnsupported, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"upper\"], \"softness\": 2}}]" },
        .{ .error_name = error.RigConstraintIkOptionUnsupported, .constraints = "[{\"name\": \"c\", \"ik\": {\"bones\": [\"upper\", \"lower\"], \"stretch\": true, \"softness\": 2}}]" },
        .{ .error_name = error.UnknownField, .constraints = "[{\"name\": \"c\", \"transform\": {\"bone\": \"helper\", \"target\": \"target\", \"mix\": 1}}]" },
        .{ .error_name = error.InvalidEnumTag, .constraints = "[{\"name\": \"c\", \"transform\": {\"bone\": \"helper\", \"target\": \"target\", \"space\": \"screen\"}}]" },
    };
    for (cases) |case| {
        const json = try std.mem.concat(allocator, u8, &.{ constraint_test_head, case.constraints, "}" });
        try std.testing.expectError(@as(ParseError, @errorCast(case.error_name)), parse(allocator, json));
    }
    // A local-space reader reads its target's own transform, which moving a bone above it leaves alone:
    // a target under the bone it moves is no cycle, and one under a bone a later constraint moves is in
    // order.
    _ = try parse(allocator, constraint_test_head ++ "[{\"name\": \"a\", \"transform\": {\"bone\": \"upper\", \"target\": \"lower\"}}]}");
    // A compressing chain may be soft: it shortens to the distance the softness eased to.
    _ = try parse(allocator, constraint_test_head ++ "[{\"name\": \"c\", \"ik\": {\"bones\": [\"upper\", \"lower\"], \"compress\": true, \"softness\": 2}}]}");
    _ = try parse(allocator, constraint_test_head ++ "[{\"name\": \"a\", \"transform\": {\"bone\": \"helper\", \"target\": \"lower\"}}, {\"name\": \"b\", \"transform\": {\"bone\": \"upper\", \"target\": \"root\"}}]}");
    // Values no JSON number spells, when a rig is made in code.
    const bones = [_]Bone{ .{ .name = "a" }, .{ .name = "b" } };
    const nan_mix = [_]Constraint{.{ .name = "c", .transform = .{ .bone = "a", .target = "b", .rotate = std.math.nan(f32) } }};
    try std.testing.expectError(error.RigConstraintMixInvalid, (Rig{ .bones = &bones, .constraints = &nan_mix }).validate());
    const infinite_offset = [_]Constraint{.{ .name = "c", .transform = .{ .bone = "a", .target = "b", .offset = .{ .x = std.math.inf(f32) } } }};
    try std.testing.expectError(error.RigValueNotFinite, (Rig{ .bones = &bones, .constraints = &infinite_offset }).validate());
    const chain = [_][]const u8{"a"};
    const infinite_softness = [_]Constraint{.{ .name = "c", .ik = .{ .bones = &chain, .softness = std.math.inf(f32) } }};
    try std.testing.expectError(error.RigValueNotFinite, (Rig{ .bones = &bones, .constraints = &infinite_softness }).validate());
}

test "a mesh is read with its vertices and triangles or its grid, weighted by hand, by a skin or by its slot's bone" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try parse(arena.allocator(),
        \\{"format": "egg9.rig", "version": 2,
        \\ "bones": [{"name": "root"}, {"name": "arm", "parent": "root", "length": 10}],
        \\ "attachments": [
        \\  {"name": "flag", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "flag",
        \\   "mesh": {"vertices": [[0, 0], [8, 0], [0, 8]], "triangles": [[0, 1, 2]]}},
        \\  {"name": "belly", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "belly",
        \\   "mesh": {"grid": {"columns": 2, "rows": 3}, "bone": "arm", "skin": {"bones": ["root", "arm"]}}},
        \\  {"name": "tail", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "tail",
        \\   "mesh": {"vertices": [[0, 0], [8, 0], [0, 8]], "triangles": [[0, 1, 2]], "bone": "root",
        \\            "weights": [[{"bone": "root", "weight": 1}], [{"bone": "root", "weight": 0.25}, {"bone": "arm", "weight": 0.75}], [{"bone": "arm", "weight": 1}]]}}]}
    );
    const flag = rig.attachments[0].mesh.?;
    try std.testing.expect(!flag.isWeighted());
    try std.testing.expectEqual(@as(usize, 3), flag.vertexCount());
    try std.testing.expectEqual([3]u32{ 0, 1, 2 }, flag.triangles.?[0]);
    // A grid of two columns and three rows: three vertices a row, four rows.
    const belly = rig.attachments[1].mesh.?;
    try std.testing.expect(belly.isWeighted());
    try std.testing.expectEqual(@as(usize, 12), belly.vertexCount());
    try std.testing.expectEqualStrings("arm", belly.skin.?.bones[1]);
    const tail = rig.attachments[2].mesh.?;
    try std.testing.expectEqual(@as(f32, 0.75), tail.weights.?[1][1].weight);
}

test "a mesh that is not whole is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const head = "{\"format\": \"egg9.rig\", \"version\": 2, \"bones\": [{\"name\": \"root\"}, {\"name\": \"arm\", \"parent\": \"root\"}], " ++
        "\"attachments\": [{\"name\": \"x\", \"atlas\": \"" ++ test_atlas ++ "\", \"sprite\": \"x\", \"mesh\": ";
    const tail = "}]}";
    const triangle = "\"vertices\": [[0, 0], [1, 0], [0, 1]], \"triangles\": [[0, 1, 2]]";
    const Case = struct { error_name: anyerror, mesh: []const u8 };
    const cases = [_]Case{
        .{ .error_name = error.RigMeshShapeInvalid, .mesh = "{}" },
        .{ .error_name = error.RigMeshShapeInvalid, .mesh = "{\"vertices\": [[0, 0]]}" },
        .{ .error_name = error.RigMeshShapeInvalid, .mesh = "{" ++ triangle ++ ", \"grid\": {\"columns\": 1, \"rows\": 1}}" },
        .{ .error_name = error.RigMeshEmpty, .mesh = "{\"vertices\": [], \"triangles\": [[0, 1, 2]]}" },
        .{ .error_name = error.RigMeshEmpty, .mesh = "{\"vertices\": [[0, 0]], \"triangles\": []}" },
        .{ .error_name = error.RigMeshGridEmpty, .mesh = "{\"grid\": {\"columns\": 0, \"rows\": 4}}" },
        // 256 by 256 cells is 257 squared vertices, past what 16 bits index.
        .{ .error_name = error.RigMeshVertexCountUnsupported, .mesh = "{\"grid\": {\"columns\": 256, \"rows\": 256}}" },
        .{ .error_name = error.RigMeshTriangleOutOfRange, .mesh = "{\"vertices\": [[0, 0], [1, 0], [0, 1]], \"triangles\": [[0, 1, 3]]}" },
        .{ .error_name = error.RigMeshWeightingInvalid, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"skin\": {\"bones\": [\"root\"]}, \"weights\": [[{\"bone\": \"root\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}]]}" },
        .{ .error_name = error.RigMeshBoneMissing, .mesh = "{" ++ triangle ++ ", \"skin\": {\"bones\": [\"root\"]}}" },
        .{ .error_name = error.RigMeshBoneMissing, .mesh = "{" ++ triangle ++ ", \"bone\": \"leg\", \"skin\": {\"bones\": [\"root\"]}}" },
        .{ .error_name = error.RigMeshBoneUnused, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\"}" },
        .{ .error_name = error.RigMeshWeightsMiscounted, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"weights\": [[{\"bone\": \"root\", \"weight\": 1}]]}" },
        .{ .error_name = error.RigMeshWeightCountInvalid, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"weights\": [[], [{\"bone\": \"root\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}]]}" },
        .{ .error_name = error.RigMeshWeightBoneMissing, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"weights\": [[{\"bone\": \"leg\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}]]}" },
        .{ .error_name = error.RigMeshWeightBoneMissing, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"skin\": {\"bones\": [\"leg\"]}}" },
        .{ .error_name = error.RigMeshWeightBoneRepeated, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"weights\": [[{\"bone\": \"root\", \"weight\": 0.5}, {\"bone\": \"root\", \"weight\": 0.5}], [{\"bone\": \"root\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}]]}" },
        .{ .error_name = error.RigMeshWeightBoneRepeated, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"skin\": {\"bones\": [\"arm\", \"arm\"]}}" },
        .{ .error_name = error.RigMeshWeightsUnnormalized, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"weights\": [[{\"bone\": \"root\", \"weight\": 0.5}, {\"bone\": \"arm\", \"weight\": 0.4}], [{\"bone\": \"root\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}]]}" },
        // Summing to 1, but by a weight past it and one below 0.
        .{ .error_name = error.RigMeshWeightsUnnormalized, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"weights\": [[{\"bone\": \"root\", \"weight\": 1.5}, {\"bone\": \"arm\", \"weight\": -0.5}], [{\"bone\": \"root\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}]]}" },
        .{ .error_name = error.RigMeshSkinEmpty, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"skin\": {\"bones\": []}}" },
    };
    for (cases) |case| {
        const json = try std.mem.concat(allocator, u8, &.{ head, case.mesh, tail });
        try std.testing.expectError(@as(ParseError, @errorCast(case.error_name)), parse(allocator, json));
    }
    // Five bones for a vertex is one more than it may follow.
    const five = [_]Bone{ .{ .name = "a" }, .{ .name = "b" }, .{ .name = "c" }, .{ .name = "d" }, .{ .name = "e" } };
    const fifths = [_]Weight{ .{ .bone = "a", .weight = 0.2 }, .{ .bone = "b", .weight = 0.2 }, .{ .bone = "c", .weight = 0.2 }, .{ .bone = "d", .weight = 0.2 }, .{ .bone = "e", .weight = 0.2 } };
    const weights = [_][]const Weight{&fifths};
    const one_vertex = [_][2]f32{.{ 0, 0 }};
    const degenerate = [_][3]u32{.{ 0, 0, 0 }};
    var attachments = [_]Attachment{.{ .name = "x", .atlas = test_atlas, .sprite = "x", .mesh = .{ .vertices = &one_vertex, .triangles = &degenerate, .bone = "a", .weights = &weights } }};
    try std.testing.expectError(error.RigMeshWeightCountInvalid, (Rig{ .bones = &five, .attachments = &attachments }).validate());
    // A vertex no JSON number spells.
    const infinite = [_][2]f32{.{ std.math.inf(f32), 0 }};
    attachments[0].mesh = .{ .vertices = &infinite, .triangles = &degenerate };
    try std.testing.expectError(error.RigValueNotFinite, (Rig{ .bones = &five, .attachments = &attachments }).validate());
    const nan_weight = [_]Weight{.{ .bone = "a", .weight = std.math.nan(f32) }};
    const nan_weights = [_][]const Weight{&nan_weight};
    attachments[0].mesh = .{ .vertices = &one_vertex, .triangles = &degenerate, .bone = "a", .weights = &nan_weights };
    try std.testing.expectError(error.RigValueNotFinite, (Rig{ .bones = &five, .attachments = &attachments }).validate());
}

/// Three slots on two bones, for the group tests: `back` and `front` on `arm`, `head` on `root`.
const group_test_head = "{\"format\": \"egg9.rig\", \"version\": 5, \"bones\": [{\"name\": \"root\"}, {\"name\": \"arm\", \"parent\": \"root\", \"length\": 10}], " ++
    "\"slots\": [{\"name\": \"back\", \"bone\": \"arm\"}, {\"name\": \"front\", \"bone\": \"arm\"}, {\"name\": \"head\", \"bone\": \"root\"}], \"groups\": ";

test "a rig's groups are read with their defaults, each slot's settings beside it, and found by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try parse(arena.allocator(), group_test_head ++
        \\[{"name": "body", "unit": "points", "light": 90, "light_space": "figure",
        \\  "outline": {"width": 2, "color": [1, 0, 0, 1]}, "shade": {"offset": 1.5}, "inner_edge": {"width": 1},
        \\  "slots": [{"slot": "front", "tone": 0.8, "tone_gradient": {"bone": "arm", "distance": 6},
        \\             "edge_fade": {"bone": "arm", "near": 2, "far": 5}, "shadow": {"offset": 3, "darkness": 0.5}},
        \\            {"slot": "back", "edge": false}]},
        \\ {"name": "plain", "slots": [{"slot": "head"}]}]}
    );
    try std.testing.expectEqual(@as(usize, 2), rig.groups.len);
    const body = rig.groups[0];
    try std.testing.expectEqual(Unit.points, body.unit);
    try std.testing.expectEqual(@as(f32, 90), body.light);
    try std.testing.expectEqual(LightSpace.figure, body.light_space);
    try std.testing.expectEqual([4]f32{ 1, 0, 0, 1 }, body.outline.?.color);
    try std.testing.expectEqual(@as(f32, 0.3), body.shade.?.darkness);
    try std.testing.expectEqual([4]f32{ 0, 0, 0, 1 }, body.inner_edge.?.color);
    const front = body.slots[0];
    try std.testing.expectEqualStrings("front", front.slot);
    try std.testing.expectEqual(@as(f32, 0.8), front.tone);
    try std.testing.expectEqual(@as(f32, 6), front.tone_gradient.?.distance);
    try std.testing.expectEqual(@as(f32, 5), front.edge_fade.?.far);
    try std.testing.expectEqual(@as(f32, 0.5), front.shadow.?.darkness);
    try std.testing.expect(front.edge);
    const back = body.slots[1];
    try std.testing.expectEqual(@as(f32, 1), back.tone);
    try std.testing.expectEqual(@as(?Gradient, null), back.tone_gradient);
    try std.testing.expectEqual(@as(?Shadow, null), back.shadow);
    try std.testing.expect(!back.edge);
    // A group with nothing but slots: the rig's pixels, the light up and to the left, no effect.
    const plain = rig.groups[1];
    try std.testing.expectEqual(Unit.rig_pixels, plain.unit);
    try std.testing.expectEqual(@as(f32, 135), plain.light);
    try std.testing.expectEqual(LightSpace.world, plain.light_space);
    try std.testing.expectEqual(@as(?Outline, null), plain.outline);
    try std.testing.expectEqual(@as(?Shade, null), plain.shade);
    try std.testing.expectEqual(@as(?InnerEdge, null), plain.inner_edge);
    try std.testing.expectEqual(@as(?usize, 1), rig.findGroup("plain"));
    try std.testing.expectEqual(@as(?usize, null), rig.findGroup("legs"));
}

test "a group that is not whole is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const Case = struct { error_name: anyerror, groups: []const u8 };
    const cases = [_]Case{
        .{ .error_name = error.RigNameEmpty, .groups = "[{\"name\": \"\", \"slots\": [{\"slot\": \"back\"}]}]" },
        .{ .error_name = error.RigGroupRepeated, .groups = "[{\"name\": \"g\", \"slots\": [{\"slot\": \"back\"}]}, {\"name\": \"g\", \"slots\": [{\"slot\": \"front\"}]}]" },
        .{ .error_name = error.RigGroupEmpty, .groups = "[{\"name\": \"g\", \"slots\": []}]" },
        .{ .error_name = error.RigGroupSlotMissing, .groups = "[{\"name\": \"g\", \"slots\": [{\"slot\": \"tail\"}]}]" },
        // A slot twice in one group, and one slot in two groups.
        .{ .error_name = error.RigGroupSlotRepeated, .groups = "[{\"name\": \"g\", \"slots\": [{\"slot\": \"back\"}, {\"slot\": \"back\"}]}]" },
        .{ .error_name = error.RigGroupSlotRepeated, .groups = "[{\"name\": \"g\", \"slots\": [{\"slot\": \"back\"}]}, {\"name\": \"h\", \"slots\": [{\"slot\": \"front\"}, {\"slot\": \"back\"}]}]" },
        .{ .error_name = error.RigGroupBoneMissing, .groups = "[{\"name\": \"g\", \"slots\": [{\"slot\": \"back\", \"tone_gradient\": {\"bone\": \"leg\", \"distance\": 1}}]}]" },
        .{ .error_name = error.RigGroupBoneMissing, .groups = "[{\"name\": \"g\", \"slots\": [{\"slot\": \"back\", \"edge_fade\": {\"bone\": \"leg\", \"far\": 1}}]}]" },
        .{ .error_name = error.RigGroupLengthInvalid, .groups = "[{\"name\": \"g\", \"outline\": {\"width\": -1}, \"slots\": [{\"slot\": \"back\"}]}]" },
        .{ .error_name = error.RigGroupLengthInvalid, .groups = "[{\"name\": \"g\", \"shade\": {\"offset\": -1}, \"slots\": [{\"slot\": \"back\"}]}]" },
        .{ .error_name = error.RigGroupLengthInvalid, .groups = "[{\"name\": \"g\", \"inner_edge\": {\"width\": -0.5}, \"slots\": [{\"slot\": \"back\"}]}]" },
        .{ .error_name = error.RigGroupLengthInvalid, .groups = "[{\"name\": \"g\", \"slots\": [{\"slot\": \"back\", \"tone_gradient\": {\"bone\": \"arm\", \"distance\": 0}}]}]" },
        .{ .error_name = error.RigGroupLengthInvalid, .groups = "[{\"name\": \"g\", \"slots\": [{\"slot\": \"back\", \"edge_fade\": {\"bone\": \"arm\", \"near\": -1, \"far\": 1}}]}]" },
        .{ .error_name = error.RigGroupLengthInvalid, .groups = "[{\"name\": \"g\", \"slots\": [{\"slot\": \"back\", \"shadow\": {\"offset\": -2}}]}]" },
        .{ .error_name = error.RigGroupFadeInvalid, .groups = "[{\"name\": \"g\", \"slots\": [{\"slot\": \"back\", \"edge_fade\": {\"bone\": \"arm\", \"near\": 4, \"far\": 2}}]}]" },
        .{ .error_name = error.RigGroupDarknessInvalid, .groups = "[{\"name\": \"g\", \"shade\": {\"offset\": 1, \"darkness\": 1.5}, \"slots\": [{\"slot\": \"back\"}]}]" },
        .{ .error_name = error.RigGroupDarknessInvalid, .groups = "[{\"name\": \"g\", \"slots\": [{\"slot\": \"back\", \"shadow\": {\"offset\": 1, \"darkness\": -0.1}}]}]" },
        .{ .error_name = error.RigGroupToneInvalid, .groups = "[{\"name\": \"g\", \"slots\": [{\"slot\": \"back\", \"tone\": -0.5}]}]" },
        .{ .error_name = error.InvalidEnumTag, .groups = "[{\"name\": \"g\", \"unit\": \"meters\", \"slots\": [{\"slot\": \"back\"}]}]" },
        .{ .error_name = error.InvalidEnumTag, .groups = "[{\"name\": \"g\", \"light_space\": \"screen\", \"slots\": [{\"slot\": \"back\"}]}]" },
        .{ .error_name = error.UnknownField, .groups = "[{\"name\": \"g\", \"slots\": [{\"slot\": \"back\", \"glow\": 1}]}]" },
    };
    for (cases) |case| {
        const json = try std.mem.concat(allocator, u8, &.{ group_test_head, case.groups, "}" });
        try std.testing.expectError(@as(ParseError, @errorCast(case.error_name)), parse(allocator, json));
    }
    // A fade whose near is its far is a step, not a refusal; a width of 0 draws nothing and is kept.
    _ = try parse(allocator, group_test_head ++ "[{\"name\": \"g\", \"outline\": {\"width\": 0}, \"slots\": [{\"slot\": \"back\", \"edge_fade\": {\"bone\": \"arm\", \"near\": 3, \"far\": 3}}]}]}");

    // More slots than a byte tells apart, and values no JSON number spells, when a rig is made in code.
    const bones = [_]Bone{.{ .name = "a" }};
    var slots: [max_groups + 1]Slot = undefined;
    var names: [max_groups + 1][4]u8 = undefined;
    var members: [max_groups + 1]GroupSlot = undefined;
    for (&slots, &names, &members, 0..) |*slot, *name, *member, index| {
        name.* = .{ 's', '0' + @as(u8, @intCast(index / 100)), '0' + @as(u8, @intCast(index / 10 % 10)), '0' + @as(u8, @intCast(index % 10)) };
        slot.* = .{ .name = name, .bone = "a" };
        member.* = .{ .slot = name };
    }
    const too_many = [_]Group{.{ .name = "g", .slots = &members }};
    try std.testing.expectError(error.RigGroupSlotCountUnsupported, (Rig{ .bones = &bones, .slots = &slots, .groups = &too_many }).validate());
    const most = [_]Group{.{ .name = "g", .slots = members[0..max_group_slots] }};
    try (Rig{ .bones = &bones, .slots = &slots, .groups = &most }).validate();
    // More groups than a byte tells apart, each of one slot of its own; and the most there may be.
    var groups: [max_groups + 1]Group = undefined;
    for (&groups, 0..) |*group, index| group.* = .{ .name = &names[index], .slots = members[index..][0..1] };
    try std.testing.expectError(error.RigGroupCountUnsupported, (Rig{ .bones = &bones, .slots = &slots, .groups = &groups }).validate());
    try (Rig{ .bones = &bones, .slots = &slots, .groups = groups[0..max_groups] }).validate();
    const nan_light = [_]Group{.{ .name = "g", .light = std.math.nan(f32), .slots = members[0..1] }};
    try std.testing.expectError(error.RigValueNotFinite, (Rig{ .bones = &bones, .slots = &slots, .groups = &nan_light }).validate());
    const nan_darkness = [_]Group{.{ .name = "g", .shade = .{ .offset = 1, .darkness = std.math.nan(f32) }, .slots = members[0..1] }};
    try std.testing.expectError(error.RigGroupDarknessInvalid, (Rig{ .bones = &bones, .slots = &slots, .groups = &nan_darkness }).validate());
    const infinite_width = [_]Group{.{ .name = "g", .outline = .{ .width = std.math.inf(f32) }, .slots = members[0..1] }};
    try std.testing.expectError(error.RigValueNotFinite, (Rig{ .bones = &bones, .slots = &slots, .groups = &infinite_width }).validate());
}

/// The bones the mask tests name: `root`, a `torso` under it, an `arm` under the torso and a `hand` under
/// the arm, and a `leg` under the root.
const mask_test_head = "{\"format\": \"egg9.rig\", \"version\": 7, \"bones\": [{\"name\": \"root\"}, " ++
    "{\"name\": \"torso\", \"parent\": \"root\"}, {\"name\": \"arm\", \"parent\": \"torso\"}, " ++
    "{\"name\": \"hand\", \"parent\": \"arm\"}, {\"name\": \"leg\", \"parent\": \"root\"}], \"masks\": ";

test "a rig's masks are read, found by name, and hold the bones they name and, with children, every bone under one" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try parse(arena.allocator(), mask_test_head ++
        \\[{"name": "upper", "bones": [{"bone": "torso"}, {"bone": "arm", "children": true}]},
        \\ {"name": "legs", "bones": [{"bone": "leg"}]},
        \\ {"name": "all", "bones": [{"bone": "root", "children": true}]}]}
    );
    try std.testing.expectEqual(@as(usize, 3), rig.masks.len);
    try std.testing.expect(!rig.masks[0].bones[0].children);
    try std.testing.expect(rig.masks[0].bones[1].children);
    try std.testing.expectEqual(@as(?usize, 1), rig.findMask("legs"));
    try std.testing.expectEqual(@as(?usize, null), rig.findMask("head"));
    // `upper` names the torso alone and the arm with everything under it: the hand two below the torso
    // is the arm's, the root above and the leg beside are neither.
    const held = [_]bool{ false, true, true, true, false };
    for (held, 0..) |expected, bone| try std.testing.expectEqual(expected, rig.isInMask(rig.masks[0], bone));
    // The torso named without children leaves out what is under it.
    const torso_only = Mask{ .name = "t", .bones = &.{.{ .bone = "torso" }} };
    for ([_]bool{ false, true, false, false, false }, 0..) |expected, bone| try std.testing.expectEqual(expected, rig.isInMask(torso_only, bone));
    for (0..rig.bones.len) |bone| try std.testing.expect(rig.isInMask(rig.masks[2], bone));
}

test "a mask that is not whole is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const Case = struct { error_name: anyerror, masks: []const u8 };
    const cases = [_]Case{
        .{ .error_name = error.RigNameEmpty, .masks = "[{\"name\": \"\", \"bones\": [{\"bone\": \"arm\"}]}]" },
        .{ .error_name = error.RigMaskRepeated, .masks = "[{\"name\": \"m\", \"bones\": [{\"bone\": \"arm\"}]}, {\"name\": \"m\", \"bones\": [{\"bone\": \"leg\"}]}]" },
        .{ .error_name = error.RigMaskEmpty, .masks = "[{\"name\": \"m\", \"bones\": []}]" },
        .{ .error_name = error.RigMaskBoneMissing, .masks = "[{\"name\": \"m\", \"bones\": [{\"bone\": \"tail\"}]}]" },
        // Named twice, with children or not: one entry says what the mask holds of a bone.
        .{ .error_name = error.RigMaskBoneRepeated, .masks = "[{\"name\": \"m\", \"bones\": [{\"bone\": \"arm\"}, {\"bone\": \"arm\", \"children\": true}]}]" },
        .{ .error_name = error.MissingField, .masks = "[{\"name\": \"m\"}]" },
        .{ .error_name = error.UnknownField, .masks = "[{\"name\": \"m\", \"bones\": [{\"bone\": \"arm\", \"descendants\": true}]}]" },
    };
    for (cases) |case| {
        const json = try std.mem.concat(allocator, u8, &.{ mask_test_head, case.masks, "}" });
        try std.testing.expectError(@as(ParseError, @errorCast(case.error_name)), parse(allocator, json));
    }
}

const shape_test_head = "{\"format\": \"egg9.rig\", \"version\": 8, \"bones\": [{\"name\": \"root\"}, {\"name\": \"arm\", \"parent\": \"root\", \"length\": 30}], " ++
    "\"slots\": [{\"name\": \"arm\", \"bone\": \"arm\", \"attachment\": \"limb\"}], \"attachments\": ";

test "a shape part is read with its defaults, its color in sRGB, and shown by a slot as any part is" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try parse(arena.allocator(), shape_test_head ++
        \\[{"name": "limb", "shape": {"length": 30, "widths": [10, 8]}, "x": 2, "rotation": 5, "points": [{"name": "hand", "x": 30}]},
        \\ {"name": "egg", "shape": {"kind": "ellipse", "length": 20, "widths": [16, 12], "overlaps": [1, 2], "color": "#8b5a3780"}},
        \\ {"name": "box", "shape": {"length": 4, "widths": [6, 6], "roundness": 0, "color": "#0B0A11"}}]}
    );
    const limb = rig.attachments[0];
    try std.testing.expectEqual(@as(?[]const u8, null), limb.atlas);
    try std.testing.expectEqual(@as(?[]const u8, null), limb.sprite);
    const shape = limb.shape.?;
    // A rounded shape, fully round, white, reaching no further than its length.
    try std.testing.expectEqual(ShapeKind.rounded, shape.kind);
    try std.testing.expectEqual(@as(?f32, null), shape.roundness);
    try std.testing.expectEqual([2]f32{ 0, 0 }, shape.overlaps);
    try std.testing.expectEqual([4]u8{ 255, 255, 255, 255 }, shape.readColor());
    try std.testing.expectEqual(@as(f32, 30), shape.span());
    try std.testing.expectEqual(@as(f32, 2), limb.x);
    try std.testing.expectEqual(@as(f32, 30), limb.points[0].x);
    const egg = rig.attachments[1].shape.?;
    try std.testing.expectEqual(ShapeKind.ellipse, egg.kind);
    try std.testing.expectEqual([2]f32{ 16, 12 }, egg.widths);
    try std.testing.expectEqual(@as(f32, 23), egg.span());
    try std.testing.expectEqual([4]u8{ 0x8b, 0x5a, 0x37, 0x80 }, egg.readColor());
    // Either case of hex digit.
    try std.testing.expectEqual([4]u8{ 0x0b, 0x0a, 0x11, 255 }, rig.attachments[2].shape.?.readColor());
    try std.testing.expectEqual(@as(?f32, 0), rig.attachments[2].shape.?.roundness);
    try std.testing.expectEqual(@as(?usize, 0), rig.findAttachment(rig.slots[0].attachment.?));
}

test "a shape that is not whole, and a part neither a sprite nor a shape or both, are refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const Case = struct { error_name: anyerror, attachments: []const u8 };
    const cases = [_]Case{
        .{ .error_name = error.RigAttachmentKindInvalid, .attachments = "[{\"name\": \"limb\"}]" },
        .{ .error_name = error.RigAttachmentKindInvalid, .attachments = "[{\"name\": \"limb\", \"atlas\": \"" ++ test_atlas ++ "\"}]" },
        .{ .error_name = error.RigAttachmentKindInvalid, .attachments = "[{\"name\": \"limb\", \"sprite\": \"arm\"}]" },
        .{ .error_name = error.RigAttachmentKindInvalid, .attachments = "[{\"name\": \"limb\", \"atlas\": \"" ++ test_atlas ++ "\", \"sprite\": \"arm\", \"shape\": {\"length\": 1, \"widths\": [1, 1]}}]" },
        .{ .error_name = error.RigAttachmentKindInvalid, .attachments = "[{\"name\": \"limb\", \"sprite\": \"arm\", \"shape\": {\"length\": 1, \"widths\": [1, 1]}}]" },
        .{ .error_name = error.RigShapeMeshUnsupported, .attachments = "[{\"name\": \"limb\", \"shape\": {\"length\": 1, \"widths\": [1, 1]}, \"mesh\": {\"grid\": {\"columns\": 1, \"rows\": 1}}}]" },
        .{ .error_name = error.RigShapeLengthInvalid, .attachments = "[{\"name\": \"limb\", \"shape\": {\"length\": -1, \"widths\": [1, 1], \"overlaps\": [2, 2]}}]" },
        .{ .error_name = error.RigShapeLengthInvalid, .attachments = "[{\"name\": \"limb\", \"shape\": {\"length\": 4, \"widths\": [1, 1], \"overlaps\": [-1, 0]}}]" },
        .{ .error_name = error.RigShapeLengthInvalid, .attachments = "[{\"name\": \"limb\", \"shape\": {\"length\": 4, \"widths\": [1, 1], \"overlaps\": [0, -1]}}]" },
        // A shape of no span at all.
        .{ .error_name = error.RigShapeLengthInvalid, .attachments = "[{\"name\": \"limb\", \"shape\": {\"length\": 0, \"widths\": [1, 1]}}]" },
        .{ .error_name = error.RigShapeWidthInvalid, .attachments = "[{\"name\": \"limb\", \"shape\": {\"length\": 4, \"widths\": [0, 1]}}]" },
        .{ .error_name = error.RigShapeWidthInvalid, .attachments = "[{\"name\": \"limb\", \"shape\": {\"length\": 4, \"widths\": [1, -2]}}]" },
        .{ .error_name = error.RigShapeRoundnessInvalid, .attachments = "[{\"name\": \"limb\", \"shape\": {\"length\": 4, \"widths\": [1, 1], \"roundness\": 1.5}}]" },
        .{ .error_name = error.RigShapeRoundnessInvalid, .attachments = "[{\"name\": \"limb\", \"shape\": {\"length\": 4, \"widths\": [1, 1], \"roundness\": -0.5}}]" },
        .{ .error_name = error.RigShapeRoundnessUnused, .attachments = "[{\"name\": \"limb\", \"shape\": {\"kind\": \"ellipse\", \"length\": 4, \"widths\": [1, 1], \"roundness\": 1}}]" },
        .{ .error_name = error.RigShapeColorInvalid, .attachments = "[{\"name\": \"limb\", \"shape\": {\"length\": 4, \"widths\": [1, 1], \"color\": \"8b5a37\"}}]" },
        .{ .error_name = error.RigShapeColorInvalid, .attachments = "[{\"name\": \"limb\", \"shape\": {\"length\": 4, \"widths\": [1, 1], \"color\": \"#8b5a3\"}}]" },
        .{ .error_name = error.RigShapeColorInvalid, .attachments = "[{\"name\": \"limb\", \"shape\": {\"length\": 4, \"widths\": [1, 1], \"color\": \"#8b5a3g\"}}]" },
        .{ .error_name = error.InvalidEnumTag, .attachments = "[{\"name\": \"limb\", \"shape\": {\"kind\": \"capsule\", \"length\": 4, \"widths\": [1, 1]}}]" },
    };
    for (cases) |case| {
        const json = try std.mem.concat(allocator, u8, &.{ shape_test_head, case.attachments, "}" });
        try std.testing.expectError(@as(ParseError, @errorCast(case.error_name)), parse(allocator, json));
    }
    // A shape of no length reaching past its head and tail has a span, and its ends at the bound pass.
    _ = try parse(allocator, shape_test_head ++ "[{\"name\": \"limb\", \"shape\": {\"length\": 0, \"widths\": [1, 1], \"overlaps\": [1, 0], \"roundness\": 1}}]}");
    _ = try parse(allocator, shape_test_head ++ "[{\"name\": \"limb\", \"shape\": {\"length\": 1, \"widths\": [1, 1], \"roundness\": 0}}]}");
    // Values no JSON number spells, when a rig is made in code.
    const bones = [_]Bone{.{ .name = "a" }};
    const infinite = [_]Attachment{.{ .name = "x", .shape = .{ .length = std.math.inf(f32), .widths = .{ 1, 1 } } }};
    try std.testing.expectError(error.RigValueNotFinite, (Rig{ .bones = &bones, .attachments = &infinite }).validate());
    // A shape a game hands a running rig, checked by itself.
    try std.testing.expectError(error.RigShapeColorInvalid, (Shape{ .length = 1, .widths = .{ 1, 1 }, .color = "red" }).validate());
    try (Shape{ .length = 1, .widths = .{ 1, 1 } }).validate();
    const nan_roundness = [_]Attachment{.{ .name = "x", .shape = .{ .length = 1, .widths = .{ 1, 1 }, .roundness = std.math.nan(f32) } }};
    try std.testing.expectError(error.RigShapeRoundnessInvalid, (Rig{ .bones = &bones, .attachments = &nan_roundness }).validate());
}

test "a rig written is read back as it was and written again to the same bytes, its defaults left out" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    // Every list and an optional of each kind, at values a float must round-trip exactly.
    const rig = try parse(allocator,
        \\{"format": "egg9.rig", "version": 8, "pixels_per_unit": 32,
        \\ "bones": [{"name": "root"}, {"name": "arm", "parent": "root", "x": 0.1, "y": -2.5, "rotation": 33.3, "length": 12, "scale_y": 0.75, "inherit": "no_scale"},
        \\           {"name": "hand", "parent": "arm", "x": 12, "length": 4}, {"name": "target", "parent": "root", "x": 20}],
        \\ "slots": [{"name": "arm", "bone": "arm", "attachment": "arm"}, {"name": "item", "bone": "hand", "color": [1, 0.5, 0.25, 1]}],
        \\ "attachments": [{"name": "arm", "shape": {"kind": "rounded", "length": 12, "widths": [5, 4.5], "overlaps": [2, 1], "roundness": 0.4, "color": "#8b5a37"}},
        \\                 {"name": "sword", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "sword", "rotation": -90, "points": [{"name": "tip", "x": 40}]}],
        \\ "constraints": [{"name": "reach", "ik": {"bones": ["arm", "hand"], "target": "target", "bend": "negative", "compress": true}}],
        \\ "groups": [{"name": "body", "outline": {"width": 2.5}, "slots": [{"slot": "arm", "tone": 0.82}, {"slot": "item", "edge": false}]}],
        \\ "masks": [{"name": "upper", "bones": [{"bone": "arm", "children": true}]}]}
    );
    var first: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer first.deinit();
    try rig.write(&first.writer);
    const again = try parse(allocator, first.written());
    try std.testing.expect(isSame(Rig, rig, again));
    var second: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer second.deinit();
    try again.write(&second.writer);
    try std.testing.expectEqualStrings(first.written(), second.written());
    // A default is left out — the root's whole transform, a slot's white — and what differs is there.
    try std.testing.expect(std.mem.indexOf(u8, first.written(), "{ \"name\": \"root\" }") != null);
    try std.testing.expect(std.mem.indexOf(u8, first.written(), "\"x\": 0.1, \"y\": -2.5, \"rotation\": 33.3") != null);
    try std.testing.expect(std.mem.indexOf(u8, first.written(), "\"scale_x\"") == null);
    // A list the rig has none of is left out; the bones are always there.
    const bare = try parse(allocator, "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"root\"}]}");
    var bare_out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer bare_out.deinit();
    try bare.write(&bare_out.writer);
    try std.testing.expectEqualStrings(
        \\{
        \\  "format": "egg9.rig",
        \\  "version": 8,
        \\  "pixels_per_unit": 100,
        \\  "bones": [
        \\    { "name": "root" }
        \\  ]
        \\}
        \\
    , bare_out.written());
}

test "a rig cloned owns everything it holds, and is the rig it was copied from" {
    var source: std.heap.ArenaAllocator = .init(std.testing.allocator);
    const rig = try parse(source.allocator(), shape_test_head ++ "[{\"name\": \"limb\", \"shape\": {\"length\": 4, \"widths\": [1, 2], \"color\": \"#102030\"}}]}");
    var copy_arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer copy_arena.deinit();
    const copy = try rig.clone(copy_arena.allocator());
    // The source's memory gone: a copy pointing into it would read freed bytes.
    source.deinit();
    try std.testing.expectEqualStrings("arm", copy.bones[1].name);
    try std.testing.expectEqualStrings("#102030", copy.attachments[0].shape.?.color);
    try copy.validate();
}
