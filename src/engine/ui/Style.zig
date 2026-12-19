//! How a `Ui` looks: its font, the art its windows, buttons and slots are drawn with, its colors and
//! its spacing. Sizes are in points — a pixel on a display of content scale 1, two on one of 2 — so a
//! UI reads the same size on any display.
//!
//! The font and the atlases are loaded assets, which must stay loaded while the `Ui` draws with them:
//! a game loads them into its own `AssetSet` (`AssetSet.loadFont`, `loadAtlas`) and keeps them there.

const std = @import("std");
const core = @import("core");
const math = @import("math");
const sprites = @import("../renderer2d/sprite/sprites.zig");
const Pose = @import("Pose.zig");
const Easing = @import("easing.zig").Easing;

/// The font every text is written in.
font: core.Assets.Font,
/// The em's height of every text, in points.
text_size: f32 = 16,
text_color: math.Color = .white,
/// A window's title, written as its first line.
title_color: math.Color = math.Color.fromSrgb8(255, 214, 140, 255),
/// A disabled button's label.
disabled_text_color: math.Color = math.Color.fromSrgb8(140, 140, 140, 255),

/// The art behind every window, sliced; `null` draws a plain rectangle.
window_panel: ?Panel = null,
/// A window's fill, or its art's tint.
window_color: math.Color = math.Color.fromSrgb8(22, 24, 30, 230),
/// How every button moves, by its state.
button_motion: Motion = .{},
/// The art behind every button, sliced and tinted by `button_colors`; `null` draws plain rectangles.
button_panel: ?Panel = null,
button_colors: States = .{
    .idle = math.Color.fromSrgb8(58, 64, 80, 255),
    .hovered = math.Color.fromSrgb8(82, 90, 112, 255),
    .pressed = math.Color.fromSrgb8(40, 44, 56, 255),
    .disabled = math.Color.fromSrgb8(44, 46, 52, 255),
},
/// The art behind every item slot, sliced and tinted by `slot_colors`; `null` draws plain shapes of
/// `slot_shape`.
slot_panel: ?Panel = null,
/// What every item slot is: the box its art is drawn over, and what of it the pointer meets — a
/// `slot_size` square for `.rectangle` and `.ellipse`, a circle then.
slot_shape: Shape = .rectangle,
slot_colors: States = .{
    .idle = math.Color.fromSrgb8(36, 40, 50, 255),
    .hovered = math.Color.fromSrgb8(62, 68, 86, 255),
    .pressed = math.Color.fromSrgb8(28, 30, 38, 255),
    .disabled = math.Color.fromSrgb8(30, 32, 36, 255),
},
/// A selected slot's tint, in place of its state's.
slot_selected_color: math.Color = math.Color.fromSrgb8(120, 100, 50, 255),
/// A progress bar's empty track and its filled part.
bar_track_color: math.Color = math.Color.fromSrgb8(16, 16, 20, 255),
bar_fill_color: math.Color = math.Color.fromSrgb8(110, 200, 90, 255),

/// Between a window's edge and what is in it.
padding: f32 = 12,
/// Between one widget and the next, along a column or a row.
spacing: f32 = 6,
/// Between a button's edge and its label.
button_padding: math.Vec2f = .{ .x = 12, .y = 6 },
/// A progress bar's size, where neither the call nor a fixed-width window says its width.
bar_width: f32 = 160,
bar_height: f32 = 10,
/// An item slot's side; a hexagonal slot's width, from corner to corner (`Shape`).
slot_size: f32 = 48,
/// How every slot moves, by its state: a card's pop under the pointer is
/// `.{ .hovered = .{ .offset = .{ .x = 0, .y = 6 }, .scale = 1.08 }, .tilt = 0.1 }`.
slot_motion: Motion = .{},

/// The art behind every tooltip, sliced and tinted by `tooltip_color`; `null` draws a plain rectangle.
tooltip_panel: ?Panel = null,
/// A tooltip's fill, or its art's tint.
tooltip_color: math.Color = math.Color.fromSrgb8(22, 24, 30, 230),
/// Between a tooltip's edge and what is in it.
tooltip_padding: math.Vec2f = .{ .x = 12, .y = 6 },
/// A tooltip's greatest width: its text wraps at its words to fit it.
tooltip_max_width: f32 = 320,
/// How far a tooltip is from the pointer, right and down.
tooltip_offset: math.Vec2f = .{ .x = 16, .y = 16 },
/// How long the pointer rests on a widget before its tooltip shows, counted in the steps `Ui.begin`
/// is handed; zero shows it on the first step the pointer is over the widget.
tooltip_delay: std.Io.Duration = .zero,
/// How a window or a box shown or hidden moves between in and out (`WindowOptions.shown`,
/// `Ui.Element.shown`).
transition: Easing = .{ .timed = .{ .duration = .fromMilliseconds(200), .curve = .ease_in_out } },
/// How a follower moves from where it starts to its point (`Ui.follower`).
follower_easing: Easing = .{ .spring = .{ .frequency = 3, .damping_ratio = 0.6 } },

/// How far a notch of the wheel scrolls a scroll area, in points.
scroll_speed: f32 = 48,
/// The bar along a scroll area's right edge showing what of it is in view, while it holds more than
/// it shows.
scroll_bar_width: f32 = 4,
scroll_bar_color: math.Color = math.Color.fromSrgb8(200, 200, 210, 140),

/// A sprite drawn sliced behind a widget: its border kept, its middle stretched
/// (`renderer2d.sprite.makeSlicedQuads`), one of the sprite's pixels to a point.
pub const Panel = struct {
    atlas: core.Assets.Atlas,
    /// The sprite's index in the atlas — the generated `<atlas>_sprites` namespace's.
    sprite: u32,
    slice: sprites.Slice,
};

/// How a kind of widget is drawn in each of its states, eased from one to the next: drawing only, the
/// pointer meeting it where it rests. One state at a time, the first of disabled, pressed, hovered,
/// selected and idle that holds. All at rest, with no tilt, it stays still and nothing is kept.
pub const Motion = struct {
    idle: Pose = .rest,
    hovered: Pose = .rest,
    pressed: Pose = .rest,
    selected: Pose = .rest,
    disabled: Pose = .rest,
    /// How it moves from one state's pose to the next: by default a spring that overshoots a little.
    easing: Easing = .{ .spring = .{ .frequency = 4, .damping_ratio = 0.55 } },
    /// How far it leans its top toward the pointer while hovered, at most, in radians — when the
    /// pointer is at its side — on top of its state's pose.
    tilt: f32 = 0,

    /// Whether it never moves.
    pub fn isStill(self: Motion) bool {
        return self.tilt == 0 and std.meta.eql(self.idle, Pose.rest) and std.meta.eql(self.hovered, Pose.rest) and
            std.meta.eql(self.pressed, Pose.rest) and std.meta.eql(self.selected, Pose.rest) and std.meta.eql(self.disabled, Pose.rest);
    }
};

/// What of a box the pointer meets, and what a background without art draws there: an item slot's
/// (`slot_shape`), or an interactive box's (`Ui.Interact.shape`), fitted to its box. The box's
/// corners outside it are not the box's: the pointer there meets what is beneath.
pub const Shape = enum {
    /// The whole box.
    rectangle,
    /// A hexagon with flat top and bottom edges, its left and right corners at the middles of the
    /// box's sides and its top and bottom edges the middle halves of the box's: regular in a box
    /// √3/2 as tall as it is wide, as a slot's is — `slot_size` wide and `slot_size` × √3/2 tall.
    /// `Ui.hexGrid` lays such slots out as a honeycomb. Without art it is drawn as the largest regular
    /// hexagon its box holds, which is the one that answers only in a box of that proportion: a
    /// hexagon of another proportion takes art.
    hexagon_flat,
    /// The ellipse inscribed in the box: a circle in a square one.
    ellipse,
};

/// A widget's color in each of its states.
pub const States = struct {
    idle: math.Color,
    hovered: math.Color,
    pressed: math.Color,
    disabled: math.Color,
};
