//! A game's own UI: windows, text, buttons, icons, progress bars, item slots — square, round or
//! hexagonal, in grids or a honeycomb — and tooltips holding any widgets, drawn on the screen layer
//! in the game's font and art (`Style`). Immediate-mode: each step the game says what
//! is on screen, and a button's call answers whether it was clicked — there is no widget tree to keep
//! in step with the game.
//!
//! ```zig
//! var ui: engine.ui.Ui = .init(allocator, .{ .font = try assets.loadFont(asset_names.inter) });
//! defer ui.deinit();
//!
//! // Each step, before the game reads its input:
//! try ui.begin(input, canvas, time_step);
//! ui.window("Workbench", .{ .anchor = .right, .offset = .{ .x = -16, .y = 0 }, .width = 320 });
//! ui.text("Health {d}/{d}", .{ health.current, health.max });
//! if (ui.button("Make a spear", .{ .enabled = in_reach })) craft(.spear);
//! if (!in_reach) ui.tooltip("Walk to it to use it", .{});
//! ui.endWindow();
//! ui.end();
//! const controls: Controls = .init(ui.input(), &bindings); // what the UI did not take
//!
//! // Each frame, before `Renderer2D.render`:
//! try ui.draw(&renderer);
//! ```
//!
//! **Laid out in Clay's model** (`Layout`): every widget is a box, and a window, a row or an element of
//! the game's own (`open`) is a box holding others — sized to fit them, to grow into the room its
//! parent leaves, to a fixed size or to a share — solved at `end`, once the step has said everything.
//! Text wraps at its words to the width its box is given. A window is a floating box kept to a point
//! of the canvas; what the game opens outside any window is laid out down the canvas itself — a bar
//! across its top, a spacer pushing what follows to its right edge.
//!
//! **A widget answers by where it was the step before**: whether the pointer is over it, and so
//! whether it was clicked, is asked of the place it was last drawn, since its call answers before the
//! step's layout is solved. A widget that appears answers nothing on its first step.
//!
//! **The UI takes input first.** A box drawn with a background — a window's panel, a button, a slot, a
//! bar the game opens with one — and an interactive box take the pointer: a press there is the UI's,
//! and `input()` is the step's input with the presses and the wheel the UI took held back, and a
//! button pressed on the UI held back until it comes up, its release included — so a click on a panel
//! is not an attack, whatever the game reads from that input, its `Input.Actions` among it. Keys
//! always pass: no widget reads them.
//!
//! **Points, y down.** Boxes are laid out in points from the canvas's top-left — its pixels over the
//! display's content scale, so a UI reads the same size on any display; the pointer is found in the
//! same points. A window's `offset` is the screen layer's (points from its anchor, y up). Widgets are
//! known by the nearest window's title and their label: text after `##` in either is not shown, so
//! buttons "Use##1" and "Use##2" both read "Use".
//!
//! **A tooltip is a popup of the widget declared last** (`beginTooltip`): while the pointer is over
//! that widget it holds whatever follows until `endTooltip` — an icon, a name, a row of costs — drawn
//! over everything by the pointer; `tooltip` is one holding a text alone.
//!
//! **A slot's shape is the style's** (`Style.slot_shape`): a hexagonal or round slot is clicked inside
//! its hexagon or its circle, not its box's corners, and `hexGrid` lays hexagonal slots out as a
//! honeycomb.
//!
//! **Any box the game opens may be interactive** (`Element.interact`): it takes the pointer in its
//! shape — the box, a hexagon or an ellipse fitted to it — whether it draws a background or not, a
//! press on it is the UI's, `lastState` says how the pointer met it once it is closed, and it moves
//! by its state as a slot does (`Element.motion`). A card to pick:
//!
//! ```zig
//! ui.open(.{
//!     .id = "fire",
//!     .layout = .{ .width = .{ .fixed = 160 }, .height = .{ .fixed = 160 * @sqrt(3.0) / 2.0 } },
//!     .background = .{ .color = card_color },
//!     .interact = .{ .shape = .hexagon_flat },
//!     .motion = .{ .hovered = .{ .offset = .{ .x = 0, .y = 12 }, .scale = 1.1 }, .tilt = 0.15 },
//! });
//! ui.text("Fire", .{});
//! ui.close();
//! if (ui.lastState().clicked) pick(.fire);
//! ```
//!
//! **Elements move, over the steps `begin` is handed.** Each is drawn in a `Pose` — moved, scaled,
//! turned and faded beside where it rests — eased toward a target by a spring or a timed curve
//! (`Easing`), carrying what it holds with it; drawing only, so the layout and where the pointer meets
//! it stay where it rests. A slot's, a button's or an interactive box's target is its state's
//! (`Style.slot_motion`, `button_motion`, `Element.motion`: a card's pop under the pointer); any
//! element's may be the game's (`animate`); a window or a box hidden (`WindowOptions.shown`,
//! `Element.shown`) eases out and is gone, and comes back the same way; and a follower (`follower`)
//! eases from where it starts to a point — the pointer, with what is in hand.
//!
//! **A label is kept at a point of the world** (`label`): a name or a health bar over a head, laid out
//! as a window's contents are, with no panel, taking no input.
//!
//! **A scroll area shows part of what it holds** (`scrollArea`): what runs past its edges is cut off,
//! the wheel over it scrolls it, no further than its end, and a bar along its right edge shows what of
//! it is in view. It fills the room its parent leaves, so a window of a height or a `max_height`
//! scrolls what does not fit:
//!
//! ```zig
//! ui.window("Log", .{ .anchor = .bottom_left, .width = 320, .max_height = 200 });
//! ui.scrollArea("lines", .{});
//! for (log.lines()) |line| ui.text("{s}", .{line});
//! ui.endScrollArea();
//! ui.endWindow();
//! ```
//!
//! Not supported yet: text fields and keyboard focus, scrolling sideways, dragging a scroll bar,
//! scrolling to a widget, and dragging items between slots.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const utils = @import("utils");

const Renderer2D = @import("../renderer2d/Renderer2D.zig");
const screen = @import("../renderer2d/screen/screen.zig");
const sprites = @import("../renderer2d/sprite/sprites.zig");
const text_layout = @import("../renderer2d/text/layout.zig");
const text_quads = @import("../renderer2d/text/quads.zig");
const Camera = @import("../camera/Camera.zig").Camera;
const Layout = @import("Layout.zig");
const Style = @import("Style.zig");
const Pose = @import("Pose.zig");
const Easing = @import("easing.zig").Easing;
const Animation = @import("Animation.zig");

const Input = core.Input;
const InputState = core.InputState;

const log = std.log.scoped(.engine);

const Ui = @This();

const button_count = std.meta.fieldNames(Input.MouseButton).len;

/// A box's identity: a label hashed with its window's, or its place in its parent. `none` is no box.
const Id = u64;
const none: Id = 0;
/// The canvas's own box, the root of everything declared outside a window.
const canvas_id: Id = std.math.maxInt(Id);

allocator: std.mem.Allocator,
/// How it looks. May be changed between steps.
style: Style,
/// The step's boxes.
layout: Layout,
/// What each of the layout's boxes is, one for one.
decls: std.ArrayList(Decl) = .empty,
/// What the last step draws, in the screen layer's pixels, in the order drawn.
quads: std.ArrayList(Renderer2D.Quad) = .empty,
/// Where a text is formatted before it is laid out.
scratch: std.ArrayList(u8) = .empty,
/// Each box of the last step, by id: where it was, and the root whose pointer it answers to.
boxes: std.AutoHashMapUnmanaged(Id, Remembered) = .empty,
/// The boxes that took the pointer in the last step — each drawn with a background — in the order
/// drawn.
takers: std.ArrayList(Remembered) = .empty,
/// Each scroll area's place in what it holds, by id, kept while it is declared each step.
scrolls: std.AutoHashMapUnmanaged(Id, Scroll) = .empty,
/// The boxes that clipped in the last step, in the order drawn: what the wheel scrolls.
scrollers: std.ArrayList(Scroller) = .empty,
/// Each moving element's animation, by id, kept while it is declared each step.
animations: std.AutoHashMapUnmanaged(Id, Kept) = .empty,
/// A moving element's quads, held back while its root is drawn so they are drawn over the rest of it.
moved: std.ArrayList(Renderer2D.Quad) = .empty,
/// Counts steps, so a scroll area not declared in one is forgotten.
step: u32 = 0,
/// The steps' durations added up: what a tooltip's delay is counted in.
clock: std.Io.Duration = .zero,
/// The widget whose tooltip the pointer rests on, and the `clock` it came to rest there at.
resting: Id = none,
rested_since: std.Io.Duration = .zero,
/// The widget a press began on, until the button comes up.
active: Id = none,
/// Buttons pressed on the UI and not yet up: held back from `input()` until they are.
captured: [button_count]bool = @splat(false),
/// The last step's input with what the UI took held back.
filtered: InputState = .{},
/// Each fallback taken, logged once.
warned: struct { invalid_text: bool = false, panel_sprite: bool = false } = .{},
frame: Frame = .{},

/// What a box is, beside where the layout puts it.
const Decl = struct {
    id: Id,
    /// The root whose pointer it answers to — its window's, the canvas's — or `none` where it lets
    /// the pointer through.
    root: Id,
    paint: Paint,
    /// What of its box the pointer meets, and what a background without art draws.
    shape: Style.Shape = .rectangle,
    /// It takes the pointer, background or none, under its root: an interactive box.
    interactive: bool = false,
    /// How it and all it holds are drawn beside where they are laid out.
    pose: Pose = .rest,
};

/// An element's animation, kept across steps.
const Kept = struct {
    animation: Animation,
    /// The step it was last declared in.
    step: u32,
    /// A window's size where it was last laid out, kept while it is gone: how far it goes out.
    size: math.Vec2f = .{ .x = 0, .y = 0 },
};

/// What a box draws.
const Paint = union(enum) {
    none,
    background: Background,
    sprite: Art,
    text: math.Color,
};

const Art = struct {
    atlas: core.Assets.Atlas,
    sprite: core.Assets.Atlas.Sprite,
    tint: math.Color,
};

/// Where a box was: its rectangle cut to what clipped it, and the whole of it and its shape.
const Remembered = struct {
    id: Id,
    rect: math.AABB2f,
    root: Id,
    bounds: math.AABB2f,
    shape: Style.Shape,

    /// Whether `point` is on what was drawn of the box.
    fn contains(self: Remembered, point: math.Vec2f) bool {
        if (!self.rect.contains(point)) return false;
        return switch (self.shape) {
            .rectangle => true,
            .hexagon_flat => isInHexagon(self.bounds, point),
            .ellipse => isInEllipse(self.bounds, point),
        };
    }
};

/// A scroll area's place in what it holds, and its size and what it held when last laid out, in
/// points along y.
const Scroll = struct {
    offset: f32 = 0,
    size: f32 = 0,
    content: f32 = 0,
    /// The step it was last declared in.
    step: u32,

    fn findMax(self: Scroll) f32 {
        return @max(self.content - self.size, 0);
    }
};

const Scroller = struct {
    id: Id,
    rect: math.AABB2f,
    root: Id,
};

/// What one step knows, from `begin` to `end`.
const Frame = struct {
    source: ?*const InputState = null,
    view: screen.View = .{ .size = .{ .width = 0, .height = 0 } },
    /// How long the step is.
    time_step: std.Io.Duration = .zero,
    pointer: math.Vec2f = .{ .x = 0, .y = 0 },
    pointer_down: bool = false,
    pointer_pressed: bool = false,
    /// The root of the topmost box under the pointer that takes it, where the boxes were last step.
    hovered_root: Id = none,
    /// The topmost box under the pointer that takes it, where the boxes were last step: the one widget
    /// a press there is for — a button inside an interactive box, not the box.
    hovered_taker: Id = none,
    open: utils.BoundedArray(Open, Layout.max_depth) = .{},
    /// The box closed last — what `tooltip` asks about — and its place in the layout, `null` where it
    /// is in none.
    last: Id = none,
    last_node: ?u32 = null,
    /// The state of the box `close` closed last.
    last_state: State = .{},
    /// The widget the open tooltip is of: what `last` is again once it ends.
    tooltip_of: Id = none,
    /// A widget asking for a tooltip was under the pointer: whatever it rests on still is.
    rested: bool = false,
    /// The pointer is over a scroll area: the wheel is the UI's.
    wheel_taken: bool = false,
};

/// A box open.
const Open = struct {
    /// Its box in the layout, or `null` for one gone without for want of memory, with all it holds.
    node: ?u32,
    id: Id,
    /// What a named widget inside it is hashed with: the nearest floating box's id.
    scope: Id,
    root: Id,
    kind: Kind,
    /// Boxes declared in it so far: what one without a name is known by.
    children: u32 = 0,
    grid: ?Grid = null,
    /// How the pointer meets it, where it is interactive (`Element.interact`).
    state: State = .{},

    const Kind = enum { canvas, window, label, row, grid, grid_row, grid_cell, scroll, element, widget, tooltip, follower };

    const Grid = struct {
        columns: u32,
        /// Cells declared so far.
        count: u32 = 0,
        /// Laid out as a honeycomb (`hexGrid`): each cell in a box of its own, every other column's
        /// half a cell down.
        honeycomb: bool = false,
    };
};

/// A box the game opens itself (`open`): how it is laid out, and what it draws.
pub const Element = struct {
    /// Known by this, hashed with its window's title; `null` is known by its place. A name keeps
    /// `isHovered`, its interaction and its motion answering for it when what comes before it
    /// changes: an interactive or moving box should have one.
    id: ?[]const u8 = null,
    layout: Layout.Box = .{},
    /// Drawn behind what it holds — in its `interact` shape, without a panel; with one, it takes the
    /// pointer.
    background: ?Background = null,
    /// Makes it interactive, as a button or a slot is: it takes the pointer in its shape, with a
    /// background or without, a press on it is the UI's, and how the pointer meets it is
    /// `lastState` once it is closed.
    interact: ?Interact = null,
    /// How it moves by its state, as `Style.slot_motion` moves a slot: eased toward its pose for
    /// hovered, pressed, selected, disabled or idle, leaning toward the pointer by its tilt. Without
    /// `interact` it takes its idle pose alone.
    motion: ?Style.Motion = null,
    /// `false` lets the pointer through it and all it holds, to what is under them and to the game.
    takes_pointer: bool = true,
    /// `false` eases it out to `out` by `Style.transition`, taking no input; once out it is declared
    /// into no box, as a hidden window is (`WindowOptions.shown`) — in a flow, what follows it then
    /// moves up into its place. `true` brings it back the same way.
    shown: bool = true,
    /// How it is drawn when out: by default, faded away where it is.
    out: Pose = .{ .alpha = 0 },
};

/// How an interactive box meets the pointer (`Element.interact`).
pub const Interact = struct {
    /// What of its box the pointer meets, fitted to it: the corners of its box outside a hexagon or an
    /// ellipse pass the pointer to what is beneath, the game included.
    shape: Style.Shape = .rectangle,
    /// A disabled box is hovered and never pressed or clicked, and takes its motion's disabled pose; a
    /// press on it is still the UI's.
    enabled: bool = true,
    /// Takes its motion's selected pose while nothing else holds: the card picked.
    selected: bool = false,
};

/// How the pointer meets an interactive box (`lastState`), by where the box was the step before.
pub const State = struct {
    /// The pointer is over it, with nothing that takes the pointer over it.
    hovered: bool = false,
    /// A press began on it and is held down.
    pressed: bool = false,
    /// It was pressed on it and released on it this step.
    clicked: bool = false,
};

/// A color, or art sliced over the box and tinted by it.
pub const Background = struct {
    color: math.Color,
    panel: ?Style.Panel = null,
};

/// Where a window is.
pub const WindowOptions = struct {
    /// The point of the canvas the window keeps to, and the window's own corner, edge or center put
    /// there: a window anchored `.right` has the middle of its right edge at the canvas's.
    anchor: screen.Anchor = .center,
    /// Points from the anchor, y up, as the screen layer's are: 16 in from the right edge is
    /// `.{ .x = -16, .y = 0 }`.
    offset: math.Vec2f = .{ .x = 0, .y = 0 },
    /// Its width in points, what it holds wrapped to it; `null` fits what it holds.
    width: ?f32 = null,
    /// Its height in points; `null` fits what it holds, no taller than `max_height`. A scroll area in
    /// it shows what does not fit.
    height: ?f32 = null,
    max_height: f32 = std.math.inf(f32),
    /// `false` eases it out by `Style.transition` — toward the edge its anchor is on until it is off
    /// the canvas, fading — taking no input; once out, what it holds is declared as ever but neither
    /// laid out nor drawn. `true` brings it back the same way. A window first declared hidden starts
    /// out, and one first declared shown starts in place.
    shown: bool = true,
};

/// Where a follower is, and where it starts.
pub const FollowerOptions = struct {
    /// The point it keeps to: the pointer, or a point of the canvas in points from its top-left.
    to: Target = .pointer,
    /// Its own corner, edge or center put at its point: `.center` holds it centered there.
    anchor: screen.Anchor = .center,
    /// Points from its point, y up as the screen layer's.
    offset: math.Vec2f = .{ .x = 0, .y = 0 },
    /// Where it is on the step it appears — its center at this rectangle's, in points from the canvas's
    /// top-left (`lastBounds`) — from which it eases to its point by `Style.follower_easing`: an item
    /// lifted out of its slot into the hand. `null` starts at its point.
    from: ?math.AABB2f = null,

    pub const Target = union(enum) {
        pointer,
        point: math.Vec2f,
    };
};

/// How large a scroll area is.
pub const ScrollOptions = struct {
    /// Its width in points; `null` grows into the room its parent leaves.
    width: ?f32 = null,
    /// Its height in points; `null` grows into the room its parent leaves — as tall as what it holds,
    /// in a window fitting what it holds.
    height: ?f32 = null,
};

/// Where a label is, from its point of the world.
pub const LabelOptions = struct {
    /// The label's own corner, edge or center put at the point: `.bottom` puts the middle of its
    /// bottom edge there — a name over a head.
    anchor: screen.Anchor = .bottom,
    /// Points from the point, y up as the screen layer's: 8 above it is `.{ .x = 0, .y = 8 }`.
    offset: math.Vec2f = .{ .x = 0, .y = 0 },
};

pub const ButtonOptions = struct {
    /// A disabled button is drawn grayed and never clicked; it still answers `tooltip`.
    enabled: bool = true,
    /// Its width in points; `null` fits its label.
    width: ?f32 = null,
};

pub const BarOptions = struct {
    /// Its width in points; `null` grows into the room it is given, no narrower than
    /// `Style.bar_width`.
    width: ?f32 = null,
    /// The filled part's color; `null` is `Style.bar_fill_color`.
    color: ?math.Color = null,
};

pub const IconOptions = struct {
    /// Its size in points; `null` is the sprite's size, a pixel to a point.
    size: ?math.Vec2f = null,
    tint: math.Color = .white,
};

/// What an item slot holds: a sprite, and how many of it.
pub const SlotItem = struct {
    atlas: core.Assets.Atlas,
    /// The sprite's index in the atlas — the generated `<atlas>_sprites` namespace's.
    sprite: u32,
    /// Written in the slot's corner when more than one.
    count: u32 = 1,
};

/// What a tooltip is, beside its style.
pub const TooltipOptions = struct {
    /// Its greatest width in points; `null` is `Style.tooltip_max_width`.
    max_width: ?f32 = null,
};

pub const SlotOptions = struct {
    /// Drawn in `Style.slot_selected_color`: the slot in hand.
    selected: bool = false,
    enabled: bool = true,
};

/// A UI drawn in `style`, which nothing else owns: its font and atlases stay loaded while it draws.
pub fn init(allocator: std.mem.Allocator, style: Style) Ui {
    return .{ .allocator = allocator, .style = style, .layout = .init(allocator) };
}

pub fn deinit(self: *Ui) void {
    self.layout.deinit();
    self.decls.deinit(self.allocator);
    self.quads.deinit(self.allocator);
    self.scratch.deinit(self.allocator);
    self.boxes.deinit(self.allocator);
    self.takers.deinit(self.allocator);
    self.scrolls.deinit(self.allocator);
    self.scrollers.deinit(self.allocator);
    self.animations.deinit(self.allocator);
    self.moved.deinit(self.allocator);
}

/// What `begin` fails with: asking `canvas` its size, its content scale and its window's.
pub const BeginError = core.WindowSystem.Canvas.Error;

/// Starts a step: `polled` is the step's input, as the game is handed it, `canvas` the one the UI is
/// drawn on — sized from its pixels and the display's content scale, its pointer found in those
/// pixels (`Canvas.pixelAt`) — and `time_step` how long the step is, as `onUpdate` is handed it.
pub fn begin(self: *Ui, polled: Input, canvas: core.WindowSystem.Canvas, time_step: std.Io.Duration) BeginError!void {
    const view: screen.View = .{ .size = try canvas.framebufferSize(), .content_scale = (try canvas.contentScale()).x };
    self.beginAt(polled, view, try canvas.pixelAt(polled.cursorPosition()), time_step);
}

/// `begin` on `view`, the pointer at `pointer_pixel` — in the output's pixels from its top-left.
fn beginAt(self: *Ui, polled: Input, view: screen.View, pointer_pixel: math.Vec2f, time_step: std.Io.Duration) void {
    std.debug.assert(self.frame.source == null); // `begin` again before `end`
    std.debug.assert(time_step.nanoseconds >= 0);
    self.clock.nanoseconds += time_step.nanoseconds;
    self.quads.clearRetainingCapacity();
    self.decls.clearRetainingCapacity();
    const scale = view.content_scale;
    // A pixel into points by the content scale, as boxes are sized — not the cursor's own
    // coordinates, which are pixels already where the scale is not their ratio (`src/core/CLAUDE.md`).
    const pointer: math.Vec2f = .{ .x = pointer_pixel.x / scale, .y = pointer_pixel.y / scale };
    self.frame = .{
        .source = polled.state,
        .view = view,
        .pointer = pointer,
        .pointer_down = polled.isMouseButtonDown(.left),
        .pointer_pressed = polled.wasMouseButtonPressed(.left),
    };
    if (self.findTakerAt(pointer)) |taker| {
        self.frame.hovered_root = taker.root;
        self.frame.hovered_taker = taker.id;
    }
    self.step +%= 1;
    self.frame.time_step = time_step;
    // The wheel scrolls the innermost scroll area under the pointer that has more to show.
    if (self.findScrollerAt(pointer)) |scroll| {
        self.frame.wheel_taken = true;
        // Held to what it holds when the area is declared.
        scroll.offset -= polled.scrollDelta().y * self.style.scroll_speed;
    }
    const canvas: math.Vec2f = .{ .x = @as(f32, @floatFromInt(view.size.width)) / scale, .y = @as(f32, @floatFromInt(view.size.height)) / scale };
    // Out of memory goes without the whole step: nothing is laid out or drawn.
    const made = made: {
        self.decls.ensureUnusedCapacity(self.allocator, 1) catch break :made false;
        self.layout.reset(canvas) catch break :made false;
        self.decls.appendAssumeCapacity(.{ .id = canvas_id, .root = canvas_id, .paint = .none });
        break :made true;
    };
    self.frame.open.append(.{ .node = if (made) 0 else null, .id = canvas_id, .scope = canvas_id, .root = canvas_id, .kind = .canvas }) catch unreachable; // Emptied above.
}

/// Ends a step: the step's boxes are laid out and drawn, ready for `draw`, and what the UI took is
/// held back from `input()`.
pub fn end(self: *Ui) void {
    std.debug.assert(self.frame.source != null and self.frame.open.len == 1); // every box closed
    if (self.frame.open.constSlice()[0].node != null) self.drawLayout();
    forgetStale(&self.scrolls, self.step);
    forgetStale(&self.animations, self.step);
    if (!self.frame.rested) self.resting = none;
    self.filterInput();
    if (!self.frame.pointer_down) self.active = none;
    self.frame.source = null;
}

/// The last step's input with what the UI took held back — what the game reads after `end`. Valid
/// until the next `begin`, and while the `Ui` stays where it is.
pub fn input(self: *const Ui) Input {
    return self.filtered.input();
}

/// Records what the last step drew on `renderer`'s screen layer, for its next `render`.
pub fn draw(self: *const Ui, renderer: *Renderer2D) std.mem.Allocator.Error!void {
    for (self.quads.items) |quad| try renderer.drawScreen(quad);
}

/// Opens a box of the game's own: what follows until `close` is inside it, laid out as `element`
/// says — a bar across the canvas, a spacer, a panel of its own design.
pub fn open(self: *Ui, element: Element) void {
    self.enterGridCell();
    const parent = self.top();
    const id = if (element.id) |name| makeId(parent.scope, name) else makeIndexId(parent.id, place_tag, parent.children);
    const pose = self.transition(id, element.shown, element.out) orelse return self.openGone(id, .element);
    const paint: Paint = if (element.background) |background| .{ .background = background } else .none;
    const takes_pointer = element.takes_pointer and element.shown;
    const how: Interact = element.interact orelse .{};
    // Asked before its box is opened, as a button is: by where it was the step before.
    const state: State = if (element.interact != null and takes_pointer) self.interact(id, how.enabled) else .{};
    self.openNode(element.layout, id, paint, takes_pointer, .element);
    self.topMut().state = state;
    if (self.top().node) |node| {
        const decl = &self.decls.items[node];
        decl.pose = pose;
        if (element.interact != null) {
            decl.shape = how.shape;
            decl.interactive = true;
        }
    }
    if (element.motion) |motion| self.moveWidget(id, motion, state, how.enabled, how.selected);
}

/// Closes the box `open` opened.
pub fn close(self: *Ui) void {
    std.debug.assert(self.top().kind == .element); // `open` first, and every row or grid in it ended
    const state = self.top().state;
    self.closeNode();
    self.frame.last_state = state;
}

/// How the pointer met the box `close` closed last, when `open` opened it — by where the box was the
/// step before, as every widget answers: all false for a box that is not interactive
/// (`Element.interact`), and on the step it appears.
pub fn lastState(self: *const Ui) State {
    return self.frame.last_state;
}

/// Whether the pointer is over the box opened last and still open, where it was last step, with
/// nothing that takes the pointer over it.
pub fn isHovered(self: *const Ui) bool {
    return self.isHoveredId(self.top().id);
}

/// Opens a window titled `title`, its title written as its first line; what follows until
/// `endWindow` is inside it, down a column. A later window is drawn over an earlier one and takes the
/// pointer first.
pub fn window(self: *Ui, title: []const u8, options: WindowOptions) void {
    std.debug.assert(self.frame.source != null); // inside `begin`
    const id = makeId(none, title);
    // Out is toward the edge its anchor is on, by its size and its offset from that edge: off the
    // canvas. Its size where it was last laid out, kept while it is gone.
    const toward: math.Vec2f = switch (options.anchor) {
        .top_left => .{ .x = -1, .y = 1 },
        .top => .{ .x = 0, .y = 1 },
        .top_right => .{ .x = 1, .y = 1 },
        .left => .{ .x = -1, .y = 0 },
        .center => .{ .x = 0, .y = 0 },
        .right => .{ .x = 1, .y = 0 },
        .bottom_left => .{ .x = -1, .y = -1 },
        .bottom => .{ .x = 0, .y = -1 },
        .bottom_right => .{ .x = 1, .y = -1 },
    };
    var size: math.Vec2f = .{ .x = 0, .y = 0 };
    const known = self.boxes.get(id);
    if (known) |box| size = .{ .x = box.bounds.max.x - box.bounds.min.x, .y = box.bounds.max.y - box.bounds.min.y };
    if (self.animations.getPtr(makeIndexId(id, transition_tag, 0))) |kept| {
        if (known != null) kept.size = size else size = kept.size;
    }
    const out: Pose = .{
        .offset = .{ .x = toward.x * (size.x + @abs(options.offset.x)), .y = toward.y * (size.y + @abs(options.offset.y)) },
        .alpha = 0,
    };
    const pose = self.transition(id, options.shown, out) orelse return self.openGone(id, .window);
    self.openNode(.{
        .width = if (options.width) |width| .{ .fixed = width } else .{ .fit = .{} },
        .height = if (options.height) |height| .{ .fixed = height } else .{ .fit = .{ .max = options.max_height } },
        .padding = .all(self.style.padding),
        .gap = self.style.spacing,
        .direction = .top_to_bottom,
        .floating = .{ .to = .canvas, .anchor = options.anchor, .target_anchor = options.anchor, .offset = .{ .x = options.offset.x, .y = -options.offset.y } },
    }, id, .{ .background = .{ .color = self.style.window_color, .panel = self.style.window_panel } }, options.shown, .window);
    if (self.top().node) |node| {
        self.decls.items[node].pose = pose;
    }
    const shown = visibleLabel(title);
    if (shown.len > 0) self.addTextNode(shown, self.style.title_color, .words);
}

/// Closes the window `window` opened.
pub fn endWindow(self: *Ui) void {
    std.debug.assert(self.top().kind == .window); // `window` first, and every row or grid in it ended
    self.closeNode();
}

/// Opens a label at `point` of the world, as `camera` shows it on the canvas: what follows until
/// `endLabel` — a name, a health bar — is laid out as in a window, with no panel, kept at the point
/// as the camera moves. It takes no input: the pointer passes through it to the game, and a button
/// in it is never clicked. Drawn in the order it is declared: labels before windows stay under them.
pub fn label(self: *Ui, camera: Camera, point: math.Vec2f, options: LabelOptions) void {
    std.debug.assert(self.frame.source != null); // inside `begin`
    const scale = self.frame.view.content_scale;
    const pixel = camera.worldToPixel(point, self.frame.view.size);
    self.openNode(.{
        .gap = self.style.spacing,
        .direction = .top_to_bottom,
        .floating = .{ .to = .{ .point = .{ .x = pixel.x / scale, .y = pixel.y / scale } }, .anchor = options.anchor, .offset = .{ .x = options.offset.x, .y = -options.offset.y } },
    }, null, .none, false, .label);
}

/// Closes the label `label` opened.
pub fn endLabel(self: *Ui) void {
    std.debug.assert(self.top().kind == .label); // `label` first, and every row or grid in it ended
    self.closeNode();
}

/// Opens a scroll area known by `name` in its window: what follows until `endScrollArea` is down a
/// column, cut to the area and scrolled by the wheel over it, which keeps its place while it is
/// declared each step.
pub fn scrollArea(self: *Ui, name: []const u8, options: ScrollOptions) void {
    self.enterGridCell();
    const id = makeId(self.top().scope, name);
    // Out of memory goes without a place for a new area: it shows its start this step.
    const scroll: ?*Scroll = scroll: {
        const entry = self.scrolls.getOrPut(self.allocator, id) catch break :scroll null;
        if (!entry.found_existing) entry.value_ptr.* = .{ .step = self.step };
        entry.value_ptr.step = self.step;
        entry.value_ptr.offset = std.math.clamp(entry.value_ptr.offset, 0, entry.value_ptr.findMax());
        break :scroll entry.value_ptr;
    };
    const offset = if (scroll) |kept| kept.offset else 0;
    self.openNode(.{
        .width = if (options.width) |width| .{ .fixed = width } else .{ .grow = .{} },
        .height = if (options.height) |height| .{ .fixed = height } else .{ .grow = .{} },
        .gap = self.style.spacing,
        .direction = .top_to_bottom,
        .clip = .{ .y = true, .offset = .{ .x = 0, .y = offset } },
    }, id, .none, true, .scroll);
    const kept = scroll orelse return;
    if (kept.content <= kept.size) return;
    // The bar: as tall against the area as the area against what it holds, as far down it as the
    // area is through what it can scroll. Where they were last laid out.
    const length = kept.size * kept.size / kept.content;
    const down = offset / kept.findMax() * (kept.size - length);
    self.openNode(.{
        .width = .{ .fixed = self.style.scroll_bar_width },
        .height = .{ .fixed = length },
        .floating = .{ .anchor = .top_right, .target_anchor = .top_right, .offset = .{ .x = 0, .y = down } },
    }, null, .{ .background = .{ .color = self.style.scroll_bar_color } }, false, .widget);
    self.closeNode();
}

/// Closes the scroll area `scrollArea` opened.
pub fn endScrollArea(self: *Ui) void {
    std.debug.assert(self.top().kind == .scroll); // `scrollArea` first, and every row or grid in it ended
    self.closeNode();
}

/// What follows until `endRow` is side by side.
pub fn row(self: *Ui) void {
    self.enterGridCell();
    self.openNode(.{ .gap = self.style.spacing }, null, .none, true, .row);
}

pub fn endRow(self: *Ui) void {
    std.debug.assert(self.top().kind == .row); // `row` first
    self.closeNode();
}

/// What follows until `endGrid` is side by side, `columns` to a row — an inventory's slots.
pub fn grid(self: *Ui, columns: u32) void {
    std.debug.assert(columns > 0);
    self.enterGridCell();
    self.openNode(.{ .gap = self.style.spacing, .direction = .top_to_bottom }, null, .none, true, .grid);
    self.topMut().grid = .{ .columns = columns };
}

/// What follows until `endGrid` is a honeycomb of hexagonal slots (`Style.Shape.hexagon_flat`),
/// `columns` to a row: every other column half a slot down, so each slot shares its edges with its
/// neighbors' with `Style.spacing` between them. Each cell is a slot's box; a widget of another size
/// in one sits in its top-left.
pub fn hexGrid(self: *Ui, columns: u32) void {
    std.debug.assert(columns > 0);
    self.enterGridCell();
    const step = self.findHoneycombStep();
    // A row of cells half a step taller than a slot, each the next a step down: rows overlap by what
    // a cell is taller than the step.
    const cell_height = self.findSlotSize().y + step.y / 2;
    self.openNode(.{ .gap = step.y - cell_height, .direction = .top_to_bottom }, null, .none, true, .grid);
    self.topMut().grid = .{ .columns = columns, .honeycomb = true };
}

/// Ends the grid `grid` or `hexGrid` opened.
pub fn endGrid(self: *Ui) void {
    if (self.top().kind == .grid_cell) self.closeNode();
    if (self.top().kind == .grid_row) self.closeNode();
    std.debug.assert(self.top().kind == .grid); // `grid` first
    self.closeNode();
}

/// Writes text formatted as `std.fmt` does, of any length, wrapped at its words to the width it is
/// given; `\n` starts a line. In `Style.text_color`.
pub fn text(self: *Ui, comptime format: []const u8, args: anytype) void {
    self.textColored(self.style.text_color, format, args);
}

/// Writes text as `text` does, in `color`: a cost the player cannot pay, a dim line under a title.
pub fn textColored(self: *Ui, color: math.Color, comptime format: []const u8, args: anytype) void {
    self.scratch.clearRetainingCapacity();
    // Out of memory goes without the text for this step.
    self.scratch.print(self.allocator, format, args) catch return;
    self.addTextNode(self.scratch.items, color, .words);
}

/// A button reading `caption`: whether it was clicked this step — pressed on it and released on it.
pub fn button(self: *Ui, caption: []const u8, options: ButtonOptions) bool {
    self.enterGridCell();
    const id = makeId(self.top().scope, caption);
    const state = self.interact(id, options.enabled);
    const padding = self.style.button_padding;
    self.openNode(.{
        .width = if (options.width) |width| .{ .fixed = width } else .{ .fit = .{} },
        .padding = .symmetric(padding.x, padding.y),
        .alignment = .{ .x = .center, .y = .center },
    }, id, .{ .background = .{ .color = pickColor(self.style.button_colors, state, options.enabled), .panel = self.style.button_panel } }, true, .widget);
    self.moveWidget(id, self.style.button_motion, state, options.enabled, false);
    self.addTextNode(visibleLabel(caption), if (options.enabled) self.style.text_color else self.style.disabled_text_color, .newlines);
    self.closeNode();
    return state.clicked;
}

/// A bar filled `fraction` of its width, from the left: health, progress. Clamped to `0..1`.
pub fn progressBar(self: *Ui, fraction: f32, options: BarOptions) void {
    self.enterGridCell();
    self.openNode(.{
        .width = if (options.width) |width| .{ .fixed = width } else .{ .grow = .{ .min = self.style.bar_width } },
        .height = .{ .fixed = self.style.bar_height },
    }, null, .{ .background = .{ .color = self.style.bar_track_color } }, true, .widget);
    // `!(fraction > 0)` is true of NaN too: a bar of no number draws empty.
    const filled = if (!(fraction > 0)) 0 else @min(fraction, 1);
    if (filled > 0) {
        self.openNode(.{ .width = .{ .percent = filled }, .height = .{ .grow = .{} } }, null, .{ .background = .{ .color = options.color orelse self.style.bar_fill_color } }, true, .widget);
        self.closeNode();
    }
    self.closeNode();
}

/// The sprite at `index` of `atlas`, a loaded atlas the game keeps loaded. An index the atlas lacks
/// draws nothing, in the size asked or none.
pub fn icon(self: *Ui, atlas: core.Assets.Atlas, index: u32, options: IconOptions) void {
    self.enterGridCell();
    const found = atlas.sprite(index);
    const size = options.size orelse if (found) |sprite| spriteSize(sprite) else math.Vec2f{ .x = 0, .y = 0 };
    const paint: Paint = if (found) |sprite| .{ .sprite = .{ .atlas = atlas, .sprite = sprite, .tint = options.tint } } else .none;
    self.openNode(.{ .width = .{ .fixed = size.x }, .height = .{ .fixed = size.y } }, null, paint, true, .widget);
    self.closeNode();
}

/// An item slot of `Style.slot_shape`, holding `item` or empty: whether it was clicked this step —
/// pressed and released inside its shape. Slots are known by `index` within their window, so an
/// inventory's are its indices.
pub fn slot(self: *Ui, index: u32, item: ?SlotItem, options: SlotOptions) bool {
    self.enterGridCell();
    const id = makeIndexId(self.top().scope, slot_tag, index);
    const state = self.interact(id, options.enabled);
    const size = self.findSlotSize();
    const shape = self.style.slot_shape;
    const color = if (options.selected) self.style.slot_selected_color else pickColor(self.style.slot_colors, state, options.enabled);
    self.openNode(.{
        .width = .{ .fixed = size.x },
        .height = .{ .fixed = size.y },
        .alignment = .{ .x = .center, .y = .center },
    }, id, .{ .background = .{ .color = color, .panel = self.style.slot_panel } }, true, .widget);
    if (self.top().node) |node| self.decls.items[node].shape = shape;
    self.moveWidget(id, self.style.slot_motion, state, options.enabled, options.selected);
    defer self.closeNode();
    const held = item orelse return state.clicked;
    const sprite = held.atlas.sprite(held.sprite) orelse return state.clicked;
    // The sprite fits inside the slot's padding, keeping its shape.
    const inset = self.style.spacing;
    const room: math.Vec2f = .{ .x = @max(size.x - 2 * inset, 0), .y = @max(size.y - 2 * inset, 0) };
    const natural = spriteSize(sprite);
    const fit = if (natural.x > 0 and natural.y > 0) @min(room.x / natural.x, room.y / natural.y) else 0;
    self.openNode(.{ .width = .{ .fixed = natural.x * fit }, .height = .{ .fixed = natural.y * fit } }, null, .{ .sprite = .{ .atlas = held.atlas, .sprite = sprite, .tint = .white } }, true, .widget);
    self.closeNode();
    if (held.count > 1) {
        self.scratch.clearRetainingCapacity();
        self.scratch.print(self.allocator, "{d}", .{held.count}) catch return state.clicked;
        // In a square's corner, or a quarter of its width in from its box's: at the right end of a
        // hexagon's bottom edge, inside a circle's.
        const in_x = switch (shape) {
            .rectangle => inset,
            .hexagon_flat, .ellipse => size.x / 4,
        };
        self.openNode(.{ .floating = .{ .anchor = .bottom_right, .target_anchor = .bottom_right, .offset = .{ .x = -in_x, .y = -inset } } }, null, .none, false, .widget);
        self.addTextNode(self.scratch.items, self.style.text_color, .newlines);
        self.closeNode();
    }
    return state.clicked;
}

/// Text shown by the pointer while it is over the widget declared last, formatted as `text`'s: a
/// tooltip holding the text alone (`beginTooltip`).
pub fn tooltip(self: *Ui, comptime format: []const u8, args: anytype) void {
    if (!self.beginTooltip(.{})) return;
    self.text(format, args);
    self.endTooltip();
}

/// Opens a tooltip of the widget declared last, while the pointer is over it: whether it is, and then
/// what follows until `endTooltip` — icons, text, bars, rows of them — is inside it, down a column.
/// It shows once the pointer has rested on the widget for `Style.tooltip_delay`, and is drawn over
/// everything in `Style.tooltip_panel`, by the pointer and kept on the canvas, no wider than its
/// greatest width, its text wrapped to it. It takes no input: a button in it is never clicked. Call
/// `endTooltip` only when it returns `true`:
///
/// ```zig
/// _ = ui.slot(index, item, .{});
/// if (ui.beginTooltip(.{})) {
///     ui.text("{s}", .{name});
///     ui.endTooltip();
/// }
/// ```
pub fn beginTooltip(self: *Ui, options: TooltipOptions) bool {
    const widget = self.frame.last;
    if (!self.isHoveredId(widget)) return false;
    self.frame.rested = true;
    if (self.resting != widget) {
        self.resting = widget;
        self.rested_since = self.clock;
    }
    if (self.clock.nanoseconds - self.rested_since.nanoseconds < self.style.tooltip_delay.nanoseconds) return false;
    const padding = self.style.tooltip_padding;
    const offset = self.style.tooltip_offset;
    const parent = self.topMut();
    // Out of the place count, so what follows is known by the same place whether it shows or not.
    const place = parent.children;
    self.openNode(.{
        .width = .{ .fit = .{ .max = options.max_width orelse self.style.tooltip_max_width } },
        .padding = .symmetric(padding.x, padding.y),
        .gap = self.style.spacing,
        .direction = .top_to_bottom,
        .floating = .{
            .to = .{ .point = .{ .x = self.frame.pointer.x + offset.x, .y = self.frame.pointer.y + offset.y } },
            .z = std.math.maxInt(i16),
            .stay_on_canvas = true,
        },
    }, makeIndexId(widget, tooltip_tag, 0), .{ .background = .{ .color = self.style.tooltip_color, .panel = self.style.tooltip_panel } }, false, .tooltip);
    parent.children = place;
    self.frame.tooltip_of = widget;
    return true;
}

/// Closes the tooltip `beginTooltip` opened.
pub fn endTooltip(self: *Ui) void {
    std.debug.assert(self.top().kind == .tooltip); // `beginTooltip` returned `true`, and every row in it ended
    self.closeNode();
    self.frame.last = self.frame.tooltip_of;
}

/// Eases the element declared last toward `target` by `easing`, from where it was last step — from
/// rest on the step it first asks — on top of whatever its state's motion draws it in. Drawing only:
/// where it is laid out and where the pointer meets it stay where it rests. Asked for each step it
/// should move; a step it is not asked for forgets it, so it starts again from rest.
pub fn animate(self: *Ui, target: Pose, easing: Easing) void {
    const node = self.frame.last_node orelse return;
    const kept = self.keep(makeIndexId(self.frame.last, animate_tag, 0), .rest) orelse return;
    kept.animation.move(target, easing, self.frame.time_step);
    const drawn = &self.decls.items[node].pose;
    drawn.* = drawn.compose(kept.animation.pose);
}

/// Where the element declared last was laid out the step before, in points from the canvas's
/// top-left — where it rests, whatever its pose — or `null` on the step it appears: where a follower
/// may start from (`FollowerOptions.from`).
pub fn lastBounds(self: *const Ui) ?math.AABB2f {
    return (self.boxes.get(self.frame.last) orelse return null).bounds;
}

/// Opens a follower known by `name`: what follows until `endFollower` — the item in hand — is drawn at
/// its point, over everything but a tooltip, down a column, easing there from where it started. It
/// takes no input: the pointer's presses pass through it, to what is beneath and to the game.
/// Declared each step it is wanted; one not declared for a step is forgotten, so it starts again
/// where its options say.
pub fn follower(self: *Ui, name: []const u8, options: FollowerOptions) void {
    std.debug.assert(self.frame.source != null); // inside `begin`
    const id = makeId(makeId(none, "##follower"), name);
    const base = switch (options.to) {
        .pointer => self.frame.pointer,
        .point => |point| point,
    };
    const at: math.Vec2f = .{ .x = base.x + options.offset.x, .y = base.y - options.offset.y };
    // Drawn moved from its point to where it starts, easing to rest there. Out of memory goes without
    // the ease: it is at its point.
    const start: Pose = if (options.from) |from| .{ .offset = .{
        .x = (from.min.x + from.max.x) / 2 - at.x,
        .y = at.y - (from.min.y + from.max.y) / 2,
    } } else .rest;
    var pose: Pose = .rest;
    // On the step it appears, exactly where it starts.
    const appears = !self.animations.contains(id);
    if (self.keep(id, start)) |kept| {
        if (!appears) kept.animation.move(.rest, self.style.follower_easing, self.frame.time_step);
        pose = kept.animation.pose;
    }
    self.openNode(.{
        .gap = self.style.spacing,
        .direction = .top_to_bottom,
        .floating = .{ .to = .{ .point = at }, .anchor = options.anchor, .z = std.math.maxInt(i16) - 1 },
    }, id, .none, false, .follower);
    if (self.top().node) |node| self.decls.items[node].pose = pose;
}

/// Closes the follower `follower` opened.
pub fn endFollower(self: *Ui) void {
    std.debug.assert(self.top().kind == .follower); // `follower` first, and every row in it ended
    self.closeNode();
}

/// The animation kept for `id` this step, at `start` if it is new; `null` for want of memory.
fn keep(self: *Ui, id: Id, start: Pose) ?*Kept {
    const entry = self.animations.getOrPut(self.allocator, id) catch return null;
    if (!entry.found_existing) entry.value_ptr.* = .{ .animation = .init(start), .step = self.step };
    entry.value_ptr.step = self.step;
    return entry.value_ptr;
}

/// Eases the widget `id`, the box open, toward its state's pose in `motion`, leaning toward the pointer
/// while hovered, on top of the pose it is drawn in. Nothing is kept while `motion` never moves; out of
/// memory, it rests.
fn moveWidget(self: *Ui, id: Id, motion: Style.Motion, state: State, enabled: bool, selected: bool) void {
    if (motion.isStill()) return;
    const node = self.top().node orelse return;
    var target = if (!enabled) motion.disabled else if (state.pressed) motion.pressed else if (state.hovered) motion.hovered else if (selected) motion.selected else motion.idle;
    if (state.hovered and motion.tilt != 0) {
        // Hovered, so where it rests is remembered. Its top toward the pointer's side: clockwise for
        // the right.
        const bounds = (self.boxes.get(id) orelse unreachable).bounds;
        const half_width = (bounds.max.x - bounds.min.x) / 2;
        if (half_width > 0) target.rotation -= motion.tilt * std.math.clamp((self.frame.pointer.x - (bounds.min.x + half_width)) / half_width, -1, 1);
    }
    const kept = self.keep(id, target) orelse return;
    kept.animation.move(target, motion.easing, self.frame.time_step);
    const drawn = &self.decls.items[node].pose;
    drawn.* = drawn.compose(kept.animation.pose);
}

/// How an element `id` shown or hidden is drawn this step: eased by `Style.transition` toward rest when
/// `shown`, toward `out` when not — or `null` once it is hidden and out. First declared, it is where
/// it is asked to be; nothing is kept for one always shown. Out of memory, it is where it is asked to
/// be.
fn transition(self: *Ui, id: Id, shown: bool, out: Pose) ?Pose {
    const key = makeIndexId(id, transition_tag, 0);
    if (shown and !self.animations.contains(key)) return .rest;
    const target: Pose = if (shown) .rest else out;
    // Drawn last step, it was in: it goes out from there.
    const start: Pose = if (self.boxes.contains(id)) .rest else target;
    const kept = self.keep(key, start) orelse return if (shown) .rest else null;
    kept.animation.move(target, self.style.transition, self.frame.time_step);
    if (!shown and kept.animation.hasArrived(out)) return null;
    return kept.animation.pose;
}

/// Opens `id`, gone: what it holds is declared into no box, known as ever.
fn openGone(self: *Ui, id: Id, kind: Open.Kind) void {
    self.topMut().children += 1;
    self.frame.open.append(.{ .node = null, .id = id, .scope = id, .root = none, .kind = kind }) catch unreachable; // boxes nested deeper than `Layout.max_depth`
}

/// Tags a slot's id apart from a box known by its place, whose index it might share, and a tooltip's
/// from both.
const slot_tag: u8 = 0;
const place_tag: u8 = 1;
const tooltip_tag: u8 = 2;
/// Tags an element's transition and the game's animation of it apart from its own id.
const transition_tag: u8 = 3;
const animate_tag: u8 = 4;

fn top(self: *const Ui) Open {
    return self.frame.open.constSlice()[self.frame.open.len - 1];
}

fn topMut(self: *Ui) *Open {
    return &self.frame.open.slice()[self.frame.open.len - 1];
}

/// Opens a box in the one open, known as `id` or by its place, drawing `paint`. A floating box starts
/// a root of its own, which takes the pointer unless `takes_pointer` is false; a box in the flow
/// answers to its parent's.
fn openNode(self: *Ui, box: Layout.Box, id: ?Id, paint: Paint, takes_pointer: bool, kind: Open.Kind) void {
    const parent = self.topMut();
    const resolved = id orelse makeIndexId(parent.id, place_tag, parent.children);
    parent.children += 1;
    const root = if (!takes_pointer) none else if (box.floating != null) resolved else parent.root;
    const scope = if (box.floating != null) resolved else parent.scope;
    const node: ?u32 = node: {
        if (parent.node == null) break :node null;
        self.decls.ensureUnusedCapacity(self.allocator, 1) catch break :node null;
        const index = self.layout.open(box) catch break :node null;
        self.decls.appendAssumeCapacity(.{ .id = resolved, .root = root, .paint = paint });
        break :node index;
    };
    self.frame.open.append(.{ .node = node, .id = resolved, .scope = scope, .root = root, .kind = kind }) catch
        unreachable; // boxes nested deeper than `Layout.max_depth`
}

fn closeNode(self: *Ui) void {
    std.debug.assert(self.frame.open.len > 1); // a box open
    const closed = self.frame.open.pop() orelse unreachable;
    if (closed.node != null) self.layout.close();
    self.frame.last = closed.id;
    self.frame.last_node = closed.node;
}

/// A text in the box open, laid out in the style's font and size.
fn addTextNode(self: *Ui, string: []const u8, color: math.Color, wrap: Layout.Text.Wrap) void {
    if (!std.unicode.utf8ValidateSlice(string)) return self.warnInvalidText();
    self.enterGridCell();
    const parent = self.topMut();
    const id = makeIndexId(parent.id, place_tag, parent.children);
    parent.children += 1;
    self.frame.last = id;
    self.frame.last_node = null;
    if (parent.node == null) return;
    self.decls.ensureUnusedCapacity(self.allocator, 1) catch return;
    self.frame.last_node = self.layout.addText(.{ .string = string, .font = self.style.font, .size = self.style.text_size, .wrap = wrap }) catch return;
    self.decls.appendAssumeCapacity(.{ .id = id, .root = parent.root, .paint = .{ .text = color } });
}

/// Inside a grid, the next cell: a new row of it opened when the last is full, and in a honeycomb
/// the cell's own box, the last one's closed.
fn enterGridCell(self: *Ui) void {
    if (self.top().kind == .grid_cell) self.closeNode();
    const opened = self.frame.open.slice();
    const in_row = opened[opened.len - 1].kind == .grid_row;
    const holder = &opened[if (in_row) opened.len - 2 else opened.len - 1];
    const cells = &(holder.grid orelse return);
    const column = cells.count % cells.columns;
    cells.count += 1;
    const step: math.Vec2f = if (cells.honeycomb) self.findHoneycombStep() else .{ .x = 0, .y = 0 };
    const slot_size = self.findSlotSize();
    if (column == 0) {
        if (in_row) self.closeNode();
        // In a honeycomb, each cell the next a step across: neighbors' boxes overlap.
        self.openNode(.{ .gap = if (cells.honeycomb) step.x - slot_size.x else self.style.spacing }, null, .none, true, .grid_row);
    }
    if (!cells.honeycomb) return;
    // Half a step taller than a slot, what it holds at its top in an even column and its bottom in an
    // odd one.
    self.openNode(.{
        .width = .{ .fixed = slot_size.x },
        .height = .{ .fixed = slot_size.y + step.y / 2 },
        .alignment = .{ .y = if (column % 2 == 0) .top else .bottom },
    }, null, .none, true, .grid_cell);
}

/// An item slot's box, by `Style.slot_shape`.
fn findSlotSize(self: *const Ui) math.Vec2f {
    const side = self.style.slot_size;
    return switch (self.style.slot_shape) {
        .rectangle, .ellipse => .{ .x = side, .y = side },
        .hexagon_flat => .{ .x = side, .y = side * @sqrt(3.0) / 2 },
    };
}

/// From a cell of a honeycomb to the next across and the next down: hexagonal slots sharing an edge
/// are their height and the spacing apart, center to center — straight down, or 30° from across.
fn findHoneycombStep(self: *const Ui) math.Vec2f {
    const apart = self.style.slot_size * @sqrt(3.0) / 2 + self.style.spacing;
    return .{ .x = apart * @sqrt(3.0) / 2, .y = apart };
}

/// The step's layout solved and drawn, root by root, and where each box went remembered for the next.
fn drawLayout(self: *Ui) void {
    // Out of memory goes without drawing the step; the last step's places stand.
    self.layout.solve() catch return;
    self.boxes.clearRetainingCapacity();
    self.takers.clearRetainingCapacity();
    self.scrollers.clearRetainingCapacity();
    const effects = self.findEffects();
    for (self.layout.roots.items) |root| {
        self.moved.clearRetainingCapacity();
        defer self.quads.appendSlice(self.allocator, self.moved.items) catch {};
        var index: ?u32 = root;
        while (index) |at| : (index = self.layout.nextInRoot(root, at)) {
            const node = self.layout.nodes.items[at];
            const rect = node.rect();
            const decl = self.decls.items[at];
            // What the pointer meets of it is what is drawn of it.
            const seen = if (node.clip) |clip| cutRect(rect, clip) else rect;
            const remembered: Remembered = .{ .id = decl.id, .rect = seen, .root = decl.root, .bounds = rect, .shape = decl.shape };
            self.boxes.put(self.allocator, decl.id, remembered) catch {};
            if (node.box.clip != null) {
                self.scrollers.append(self.allocator, .{ .id = decl.id, .rect = seen, .root = decl.root }) catch {};
                if (self.scrolls.getPtr(decl.id)) |scroll| {
                    scroll.size = node.size.y;
                    scroll.content = node.content.y;
                }
            }
            // Wholly cut off, it draws nothing.
            if (node.clip != null and (seen.min.x >= seen.max.x or seen.min.y >= seen.max.y)) continue;
            const first = self.quads.items.len;
            switch (decl.paint) {
                .none => {},
                .background => |background| {
                    // Art draws its shape exactly; without it, the shape is drawn.
                    if (background.panel != null) {
                        self.writePanel(background.panel, rect, background.color);
                    } else switch (decl.shape) {
                        .rectangle => self.writeRect(rect, background.color),
                        .hexagon_flat => self.writeHexagon(rect, background.color),
                        .ellipse => self.writeEllipse(rect, background.color),
                    }
                },
                .sprite => |art| self.writeSprite(art.atlas, art.sprite, rect, art.tint),
                .text => |color| self.writeLines(at, color),
            }
            // What draws a background takes the pointer, as an interactive box does without one.
            if (decl.root != none and (decl.paint == .background or decl.interactive)) self.takers.append(self.allocator, remembered) catch {};
            if (node.clip) |clip| {
                const pixels = self.placeClip(clip);
                for (self.quads.items[first..]) |*quad| quad.clip = pixels;
            }
            // Posed by each moving element it is inside of, the innermost first; held back to be drawn
            // over the rest of its root when one of them is inside the root.
            var held = false;
            const written = self.quads.items[first..];
            var effect_index = effects.len;
            while (effect_index > 0) {
                effect_index -= 1;
                const effect = effects.constSlice()[effect_index];
                if (at < effect.start or at >= effect.end) continue;
                for (written) |*quad| effect.apply(quad);
                if (effect.start != root) held = true;
            }
            if (!held) continue;
            self.moved.appendSlice(self.allocator, written) catch continue;
            self.quads.shrinkRetainingCapacity(first);
        }
    }
}

/// A moving element's pose, applied to its quads and its descendants', each a floating root of its own
/// included.
const Effect = struct {
    /// The element's subtree: `start..end` in the layout.
    start: u32,
    end: u32,
    /// Its center where it rests, in the screen layer's pixels, which its quads turn and scale about.
    center: math.Vec2f,
    /// Its pose, its offset in pixels.
    pose: Pose,

    fn apply(self: Effect, quad: *Renderer2D.Quad) void {
        const cos = @cos(self.pose.rotation);
        const sin = @sin(self.pose.rotation);
        const scale = self.pose.scale;
        const dx = quad.transform.position.x - self.center.x;
        const dy = quad.transform.position.y - self.center.y;
        quad.transform.position.x = self.center.x + (cos * dx - sin * dy) * scale + self.pose.offset.x;
        quad.transform.position.y = self.center.y + (sin * dx + cos * dy) * scale + self.pose.offset.y;
        quad.transform.scale.x *= scale;
        quad.transform.scale.y *= scale;
        quad.transform.rotation += self.pose.rotation;
        quad.tint.a *= self.pose.alpha;
    }
};

/// The step's effects: each element drawn in a pose other than rest, in the order declared, so one
/// inside another comes after it. Past as many as are kept, an element is drawn as it rests.
fn findEffects(self: *const Ui) utils.BoundedArray(Effect, 64) {
    var effects: utils.BoundedArray(Effect, 64) = .{};
    const scale = self.frame.view.content_scale;
    for (self.decls.items, self.layout.nodes.items, 0..) |decl, node, index| {
        // Within a ten-thousandth of rest, drawn at rest.
        if (decl.pose.isNear(.rest, 1e-4)) continue;
        var pose = decl.pose;
        pose.offset = .{ .x = pose.offset.x * scale, .y = pose.offset.y * scale };
        effects.append(.{ .start = @intCast(index), .end = node.end, .center = self.placeInPixels(node.rect()).xy(), .pose = pose }) catch break;
    }
    return effects;
}

/// `rect` cut to `clip`, perhaps to nothing: a minimum past its maximum.
fn cutRect(rect: math.AABB2f, clip: math.AABB2f) math.AABB2f {
    return .{
        .min = .{ .x = @max(rect.min.x, clip.min.x), .y = @max(rect.min.y, clip.min.y) },
        .max = .{ .x = @min(rect.max.x, clip.max.x), .y = @min(rect.max.y, clip.max.y) },
    };
}

/// `clip`, in points from the canvas's top-left, as the output's pixels a quad is cut to; an
/// unbounded side reaches far past the output.
fn placeClip(self: *const Ui, clip: math.AABB2f) math.Recti {
    const scale = self.frame.view.content_scale;
    const limit: f32 = 1 << 29; // twice it still fits an `i32`
    const x0: i32 = @intFromFloat(std.math.clamp(@round(clip.min.x * scale), -limit, limit));
    const y0: i32 = @intFromFloat(std.math.clamp(@round(clip.min.y * scale), -limit, limit));
    const x1: i32 = @intFromFloat(std.math.clamp(@round(clip.max.x * scale), -limit, limit));
    const y1: i32 = @intFromFloat(std.math.clamp(@round(clip.max.y * scale), -limit, limit));
    return .{
        .origin = .{ .x = x0, .y = y0 },
        .size = .{ .width = @intCast(@max(x1 - x0, 0)), .height = @intCast(@max(y1 - y0, 0)) },
    };
}

/// The scroll area the wheel scrolls at `pointer`: the last drawn of those under it last step — the
/// innermost — that answer to the root under the pointer and hold more than they show.
fn findScrollerAt(self: *Ui, pointer: math.Vec2f) ?*Scroll {
    var index = self.scrollers.items.len;
    while (index > 0) {
        index -= 1;
        const scroller = self.scrollers.items[index];
        if (!scroller.rect.contains(pointer)) continue;
        if (self.frame.hovered_root != none and scroller.root != self.frame.hovered_root) continue;
        const scroll = self.scrolls.getPtr(scroller.id) orelse continue;
        if (scroll.findMax() > 0) return scroll;
    }
    return null;
}

/// Forgets what of `map` — scroll areas, animations — was not declared in `step`, a few a step.
fn forgetStale(map: anytype, step: u32) void {
    var stale: utils.BoundedArray(Id, 16) = .{};
    var entries = map.iterator();
    while (entries.next()) |entry| {
        if (entry.value_ptr.step == step) continue;
        stale.append(entry.key_ptr.*) catch break;
    }
    for (stale.constSlice()) |id| _ = map.remove(id);
}

/// The root of the topmost box that took the pointer at `pointer` last step, or `none`.
fn findTakerAt(self: *const Ui, pointer: math.Vec2f) ?Remembered {
    var index = self.takers.items.len;
    while (index > 0) {
        index -= 1;
        const taker = self.takers.items[index];
        if (taker.contains(pointer)) return taker;
    }
    return null;
}

/// Whether the box `id` is under the pointer, where it was last step, with nothing that takes the
/// pointer over it.
fn isHoveredId(self: *const Ui, id: Id) bool {
    if (self.frame.hovered_root == none) return false;
    const known = self.boxes.get(id) orelse return false;
    return known.root == self.frame.hovered_root and known.contains(self.frame.pointer);
}

/// Whether `point` is inside the hexagon with flat top and bottom edges whose corners touch the
/// middles of `box`'s left and right sides, its top and bottom edges the middle halves of the box's.
fn isInHexagon(box: math.AABB2f, point: math.Vec2f) bool {
    const half_x = (box.max.x - box.min.x) / 2;
    const half_y = (box.max.y - box.min.y) / 2;
    if (half_x <= 0 or half_y <= 0) return false;
    // As a share of the half sizes from the center: the slanted edges run from (1, 0) to (½, ±1).
    const u = @abs(point.x - (box.min.x + half_x)) / half_x;
    const v = @abs(point.y - (box.min.y + half_y)) / half_y;
    return v <= 1 and u + v / 2 <= 1;
}

/// Whether `point` is inside the ellipse inscribed in `box`.
fn isInEllipse(box: math.AABB2f, point: math.Vec2f) bool {
    const half_x = (box.max.x - box.min.x) / 2;
    const half_y = (box.max.y - box.min.y) / 2;
    if (half_x <= 0 or half_y <= 0) return false;
    const u = (point.x - (box.min.x + half_x)) / half_x;
    const v = (point.y - (box.min.y + half_y)) / half_y;
    return u * u + v * v <= 1;
}

/// How the pointer meets the widget `id`: a press on it makes it active until the button is up, and
/// it is clicked when that release is on it too.
fn interact(self: *Ui, id: Id, enabled: bool) State {
    // Only the topmost of what takes the pointer: a button inside an interactive box is pressed, the
    // box is not.
    const hovered = self.isHoveredId(id) and self.frame.hovered_taker == id and (self.active == none or self.active == id);
    if (!enabled) return .{ .hovered = hovered };
    if (hovered and self.frame.pointer_pressed) self.active = id;
    const mine = self.active == id;
    return .{ .hovered = hovered, .pressed = mine and self.frame.pointer_down, .clicked = mine and hovered and !self.frame.pointer_down };
}

fn pickColor(states: Style.States, state: State, enabled: bool) math.Color {
    if (!enabled) return states.disabled;
    if (state.pressed) return states.pressed;
    if (state.hovered) return states.hovered;
    return states.idle;
}

/// The step's input, less what the UI took: when the pointer is over a box that takes it or a press
/// on the UI is held, the presses and the wheel; and a button pressed on the UI until it is up, its
/// release with it.
fn filterInput(self: *Ui) void {
    const source = self.frame.source orelse unreachable;
    self.filtered = source.*;
    if (self.frame.hovered_root != none or self.active != none) {
        for (source.buttons_pressed, &self.captured) |pressed, *captured| {
            if (pressed) captured.* = true;
        }
        self.filtered.buttons_pressed = @splat(false);
        self.filtered.scroll_delta = .{ .x = 0, .y = 0 };
    }
    if (self.frame.wheel_taken) self.filtered.scroll_delta = .{ .x = 0, .y = 0 };
    for (&self.captured, 0..) |*captured, button_index| {
        if (!captured.*) continue;
        self.filtered.buttons_down[button_index] = false;
        self.filtered.buttons_pressed[button_index] = false;
        self.filtered.buttons_released[button_index] = false;
        if (!source.buttons_down[button_index]) captured.* = false;
    }
}

/// The text box at `index`'s lines, each placed in its box by the text's alignment.
fn writeLines(self: *Ui, index: u32, color: math.Color) void {
    const node = self.layout.nodes.items[index];
    const laid_text = node.text orelse unreachable; // a text's paint
    const scale = self.frame.view.content_scale;
    const height: f32 = @floatFromInt(self.frame.view.size.height);
    for (self.layout.textLines(index), 0..) |line, line_index| {
        const x = node.position.x + switch (laid_text.alignment) {
            .left => 0,
            .center => (node.size.x - line.width) / 2,
            .right => node.size.x - line.width,
        };
        const baseline = node.position.y + laid_text.ascent() + @as(f32, @floatFromInt(line_index)) * laid_text.lineHeight();
        const placement: text_quads.Placement = .{
            .transform = .{ .position = .{ .x = x * scale, .y = height - baseline * scale, .z = 0 } },
            .size = laid_text.size * scale,
            .color = color,
            .layer = .screen,
        };
        var glyphs = text_layout.Layout.init(laid_text.font, self.layout.lineString(line), .left) catch unreachable; // checked by `addTextNode`
        while (glyphs.next()) |glyph| self.quads.append(self.allocator, text_quads.makeQuad(laid_text.font, glyph, placement)) catch return;
    }
}

fn warnInvalidText(self: *Ui) void {
    if (self.warned.invalid_text) return;
    self.warned.invalid_text = true;
    log.warn("ui: a text that is not UTF-8 is not drawn", .{});
}

/// `rect`, in points from the canvas's top-left, as the screen layer's placement in pixels, y up.
fn placeInPixels(self: *const Ui, rect: math.AABB2f) math.Transform2D {
    const scale = self.frame.view.content_scale;
    const height: f32 = @floatFromInt(self.frame.view.size.height);
    return .{
        .position = .{ .x = (rect.min.x + rect.max.x) / 2 * scale, .y = height - (rect.min.y + rect.max.y) / 2 * scale, .z = 0 },
        .scale = .{ .x = (rect.max.x - rect.min.x) * scale, .y = (rect.max.y - rect.min.y) * scale },
    };
}

fn writeRect(self: *Ui, rect: math.AABB2f, color: math.Color) void {
    self.quads.append(self.allocator, .{ .transform = self.placeInPixels(rect), .texture = null, .tint = color }) catch {};
}

/// The largest regular hexagon with flat top and bottom edges that `rect` holds, centered in it, of
/// `color` — the hexagon fitted to `rect` itself when `rect` is √3/2 as tall as it is wide: three
/// rectangles across its pairs of opposite edges, which overlap, so a translucent color is deeper in
/// the middle.
fn writeHexagon(self: *Ui, rect: math.AABB2f, color: math.Color) void {
    const width = @min(rect.max.x - rect.min.x, (rect.max.y - rect.min.y) * 2 / @sqrt(3.0));
    const height = width * @sqrt(3.0) / 2;
    const center: math.Vec2f = .{ .x = (rect.min.x + rect.max.x) / 2, .y = (rect.min.y + rect.max.y) / 2 };
    const pixels = self.placeInPixels(.{
        .min = .{ .x = center.x - width / 2, .y = center.y - height / 2 },
        .max = .{ .x = center.x + width / 2, .y = center.y + height / 2 },
    });
    for ([_]f32{ 0, std.math.pi / 3.0, -std.math.pi / 3.0 }) |rotation| {
        var transform = pixels;
        transform.scale.x /= 2;
        transform.rotation = rotation;
        self.quads.append(self.allocator, .{ .transform = transform, .texture = null, .tint = color }) catch return;
    }
}

/// The ellipse of `color` inscribed in `rect`: one quad cut to it by the renderer.
fn writeEllipse(self: *Ui, rect: math.AABB2f, color: math.Color) void {
    self.quads.append(self.allocator, .{ .transform = self.placeInPixels(rect), .texture = null, .tint = color, .coverage = .{ .ellipse = .{} } }) catch {};
}

/// `panel`'s art sliced over `rect` and tinted `color`, or a plain rectangle of `color` without art —
/// and for art whose sprite its atlas lacks, logged once.
fn writePanel(self: *Ui, panel: ?Style.Panel, rect: math.AABB2f, color: math.Color) void {
    const art = panel orelse return self.writeRect(rect, color);
    const sprite = art.atlas.sprite(art.sprite) orelse {
        if (!self.warned.panel_sprite) {
            self.warned.panel_sprite = true;
            log.warn("ui: the style's atlas has no sprite {d}; drawn as a plain rectangle", .{art.sprite});
        }
        return self.writeRect(rect, color);
    };
    var quads = sprites.makeSlicedQuads(art.atlas, sprite, art.slice, self.frame.view.content_scale, self.placeInPixels(rect), color);
    self.quads.appendSlice(self.allocator, quads.constSlice()) catch {};
}

/// `sprite` stretched over `rect`.
fn writeSprite(self: *Ui, atlas: core.Assets.Atlas, sprite: core.Assets.Atlas.Sprite, rect: math.AABB2f, tint: math.Color) void {
    const natural = spriteSize(sprite);
    if (natural.x == 0 or natural.y == 0) return;
    const pixels = self.placeInPixels(rect);
    var quad = sprites.makeQuad(atlas.page, 1, sprite, .{
        .position = pixels.position,
        .scale = .{ .x = pixels.scale.x / natural.x, .y = pixels.scale.y / natural.y },
        .tint = tint,
    });
    quad.filter = atlas.filter;
    self.quads.append(self.allocator, quad) catch {};
}

fn spriteSize(sprite: core.Assets.Atlas.Sprite) math.Vec2f {
    return .{ .x = @floatFromInt(sprite.size.width), .y = @floatFromInt(sprite.size.height) };
}

/// `name` without what follows `##`.
fn visibleLabel(name: []const u8) []const u8 {
    const end_index = std.mem.indexOf(u8, name, "##") orelse return name;
    return name[0..end_index];
}

fn makeId(seed: Id, name: []const u8) Id {
    const id = std.hash.Wyhash.hash(seed, name);
    return if (id == none or id == canvas_id) 1 else id;
}

fn makeIndexId(seed: Id, tag: u8, index: u32) Id {
    // The bytes start with a tag below any a label's UTF-8 starts with, so an index and a label never
    // share an id, nor a slot and a box known by its place.
    var bytes: [5]u8 = undefined;
    bytes[0] = tag;
    std.mem.writeInt(u32, bytes[1..5], index, .little);
    return makeId(seed, &bytes);
}

const testing = struct {
    const window_handle: core.WindowSystem.WindowHandle = .{ .value = 1 };
    const view: screen.View = .{ .size = .{ .width = 800, .height = 600 } };

    fn style() Style {
        return .{ .font = text_layout.testing.font() };
    }

    /// A step's length: a 60th of a second, to the nanosecond.
    const time_step: std.Io.Duration = .fromNanoseconds(16_666_667);

    /// A step begun on `view` as on a Mac, where a cursor's coordinates are points: its pixel is the
    /// cursor times the content scale.
    fn begin(ui: *Ui, polled: Input, on: screen.View) void {
        const cursor = polled.cursorPosition();
        ui.beginAt(polled, on, .{ .x = cursor.x * on.content_scale, .y = cursor.y * on.content_scale }, time_step);
    }

    fn moveTo(state: *InputState, x: f32, y: f32) void {
        state.apply(.{ .cursor_moved = .{ .window = window_handle, .position = .{ .x = x, .y = y } } });
    }

    fn click(state: *InputState, action: Input.KeyAction) void {
        state.apply(.{ .mouse_button = .{ .window = window_handle, .button = .left, .action = action, .mods = .{} } });
    }

    /// One step of a window at the top-left, 16 points in, holding a button labeled "AA": whether it
    /// was clicked.
    fn stepButton(ui: *Ui, state: *const InputState, enabled: bool) bool {
        testing.begin(ui, state.input(), view);
        ui.window("##w", .{ .anchor = .top_left, .offset = .{ .x = 16, .y = -16 } });
        const clicked = ui.button("AA", .{ .enabled = enabled });
        ui.tooltip("A", .{});
        ui.endWindow();
        ui.end();
        return clicked;
    }

    /// One step of a window at the canvas's top-left, no taller than 100 points, scrolling six buttons
    /// "AA": whether the first was clicked.
    fn stepScroll(ui: *Ui, state: *const InputState) bool {
        testing.begin(ui, state.input(), view);
        ui.window("##log", .{ .anchor = .top_left, .max_height = 100 });
        ui.scrollArea("lines", .{});
        var clicked = false;
        for (0..6) |index| {
            var name: [8]u8 = undefined;
            const pressed = ui.button(std.fmt.bufPrint(&name, "AA##{d}", .{index}) catch unreachable, .{});
            if (index == 0) clicked = pressed;
        }
        ui.endScrollArea();
        ui.endWindow();
        ui.window("##short", .{ .anchor = .top_right, .max_height = 100 });
        _ = ui.button("AA", .{});
        ui.endWindow();
        ui.end();
        return clicked;
    }

    fn wheel(state: *InputState, notches: f32) void {
        state.apply(.{ .scrolled = .{ .window = window_handle, .delta = .{ .x = 0, .y = notches } } });
    }

    fn expectQuad(quad: Renderer2D.Quad, center: math.Vec2f, size: math.Vec2f) !void {
        try std.testing.expectApproxEqAbs(center.x, quad.transform.position.x, 1e-3);
        try std.testing.expectApproxEqAbs(center.y, quad.transform.position.y, 1e-3);
        try std.testing.expectApproxEqAbs(size.x, quad.transform.scale.x, 1e-3);
        try std.testing.expectApproxEqAbs(size.y, quad.transform.scale.y, 1e-3);
    }
};

// The testing font's "AA": 1 em wide (two advances of 0.5), its line 1.2 em tall (ascent 0.9,
// descent -0.3). At 16 points to the em a button of it is 16 + 2 × 12 points wide and 19.2 + 2 × 6
// tall, and its window, 12 points of padding around it, 64 by 55.2.

test "a window is drawn on the step it appears, kept to its anchor" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    _ = testing.stepButton(&ui, &state, true);
    // The window's rectangle, the button's, and the label's two glyphs.
    try std.testing.expectEqual(@as(usize, 4), ui.quads.items.len);
    // Its top-left 16 points in from the canvas's, 64 by 55.2: centered on (48, 43.6) from the top,
    // which is 600 - 43.6 pixels up from the bottom.
    try testing.expectQuad(ui.quads.items[0], .{ .x = 48, .y = 556.4 }, .{ .x = 64, .y = 55.2 });
    // The button inside its padding: from (28, 28) to (68, 59.2).
    try testing.expectQuad(ui.quads.items[1], .{ .x = 48, .y = 600 - 43.6 }, .{ .x = 40, .y = 31.2 });
}

test "a window is placed in pixels at the display's content scale, its offset in points" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    const view: screen.View = .{ .size = .{ .width = 800, .height = 600 }, .content_scale = 2 };
    testing.begin(&ui, state.input(), view);
    ui.window("##w", .{ .anchor = .bottom_right, .offset = .{ .x = -10, .y = 10 }, .width = 100 });
    ui.text("AA", .{});
    ui.endWindow();
    ui.end();
    // 100 points wide and 19.2 + 24 tall, its bottom-right 10 points in from the canvas's (400 by 300
    // points): from (290, 246.8) to (390, 290) in points, doubled in pixels and y up.
    try testing.expectQuad(ui.quads.items[0], .{ .x = 680, .y = 600 - 2 * (246.8 + 290.0) / 2.0 }, .{ .x = 200, .y = 86.4 });
}

test "a text in a window of a width wraps at its words, and the window grows down to hold it" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    testing.begin(&ui, state.input(), testing.view);
    ui.window("##w", .{ .anchor = .top_left, .width = 64 });
    ui.text("AA AA AA", .{});
    ui.endWindow();
    ui.end();
    // 40 points inside: "AA AA" is 16 + 4 + 16, so "AA" goes to a second line. Two lines are
    // 0.9 + 0.3 + 1.2 em, 38.4 points, and the window 12 more on each side.
    try std.testing.expectEqual(@as(usize, 1 + 6), ui.quads.items.len);
    try testing.expectQuad(ui.quads.items[0], .{ .x = 32, .y = 600 - 31.2 }, .{ .x = 64, .y = 62.4 });
    // The second line's glyph: its baseline 12 + 14.4 + 19.2 down, its ink 11.2 tall above it.
    try std.testing.expectApproxEqAbs(@as(f32, 600 - (45.6 - 5.6)), ui.quads.items[6].transform.position.y, 1e-3);
    // Its second glyph, an advance of 8 in, its ink 8 wide.
    try std.testing.expectApproxEqAbs(@as(f32, 12 + 8 + 4), ui.quads.items[6].transform.position.x, 1e-3);
}

test "the game's own boxes lay out down the canvas: a bar across its top, a spacer pushing what follows right" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    var hovered = false;
    for (0..2) |step| {
        state.beginFrame();
        if (step == 1) testing.moveTo(&state, 790, 10);
        testing.begin(&ui, state.input(), testing.view);
        ui.open(.{ .layout = .{ .width = .{ .grow = .{} }, .padding = .all(4) }, .background = .{ .color = .black } });
        ui.text("AA", .{});
        ui.open(.{ .layout = .{ .width = .{ .grow = .{} } } });
        ui.close();
        ui.open(.{ .id = "day", .layout = .{ .width = .{ .fixed = 30 }, .height = .{ .fixed = 10 } }, .background = .{ .color = .white } });
        hovered = ui.isHovered();
        ui.close();
        ui.close();
        ui.end();
    }
    // The bar the canvas's width and 4 + 19.2 + 4 tall; the last box at its right, inside its padding.
    try testing.expectQuad(ui.quads.items[0], .{ .x = 400, .y = 600 - 13.6 }, .{ .x = 800, .y = 27.2 });
    try testing.expectQuad(ui.quads.items[3], .{ .x = 800 - 4 - 15, .y = 600 - 9 }, .{ .x = 30, .y = 10 });
    try std.testing.expect(hovered);
    // Over the bar, a press is the UI's.
    try std.testing.expect(!ui.input().wasMouseButtonPressed(.left) and ui.frame.hovered_root != none);
}

test "a button is clicked when it is pressed and released on it, not when released elsewhere" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    try std.testing.expect(!testing.stepButton(&ui, &state, true)); // placed

    state.beginFrame();
    testing.moveTo(&state, 40, 40);
    testing.click(&state, .press);
    try std.testing.expect(!testing.stepButton(&ui, &state, true));
    state.beginFrame();
    testing.click(&state, .release);
    try std.testing.expect(testing.stepButton(&ui, &state, true));

    // Pressed on it, released off it.
    state.beginFrame();
    testing.click(&state, .press);
    try std.testing.expect(!testing.stepButton(&ui, &state, true));
    state.beginFrame();
    testing.moveTo(&state, 300, 300);
    testing.click(&state, .release);
    try std.testing.expect(!testing.stepButton(&ui, &state, true));

    // Pressed and released within one step, as a quick click is.
    state.beginFrame();
    testing.moveTo(&state, 40, 40);
    testing.click(&state, .press);
    testing.click(&state, .release);
    try std.testing.expect(testing.stepButton(&ui, &state, true));
}

test "a widget answers by where it was the step before" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    _ = testing.stepButton(&ui, &state, true);
    // Clicked where the button was, in the step it moves away: a click.
    state.beginFrame();
    testing.moveTo(&state, 40, 40);
    testing.click(&state, .press);
    testing.click(&state, .release);
    testing.begin(&ui, state.input(), testing.view);
    ui.window("##w", .{ .anchor = .bottom_right });
    try std.testing.expect(ui.button("AA", .{}));
    ui.endWindow();
    ui.end();
    // A step with no window: the next press there is the game's.
    testing.begin(&ui, state.input(), testing.view);
    ui.end();
    state.beginFrame();
    testing.click(&state, .press);
    testing.begin(&ui, state.input(), testing.view);
    ui.end();
    try std.testing.expect(ui.input().wasMouseButtonPressed(.left));
}

test "a disabled button is never clicked, and still shows its tooltip" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    _ = testing.stepButton(&ui, &state, false);
    state.beginFrame();
    testing.moveTo(&state, 40, 40);
    testing.click(&state, .press);
    testing.click(&state, .release);
    try std.testing.expect(!testing.stepButton(&ui, &state, false));
    // The window, the button, its label's two glyphs, then the tooltip's box and its one glyph.
    try std.testing.expectEqual(@as(usize, 6), ui.quads.items.len);
    // Its box 16 points right and down of the pointer, around "A": 8 + 24 by 19.2 + 12.
    try testing.expectQuad(ui.quads.items[4], .{ .x = 56 + 16, .y = 600 - (56 + 15.6) }, .{ .x = 32, .y = 31.2 });
    // Away from the button, no tooltip.
    state.beginFrame();
    testing.moveTo(&state, 300, 300);
    _ = testing.stepButton(&ui, &state, false);
    try std.testing.expectEqual(@as(usize, 4), ui.quads.items.len);
}

test "a tooltip shows once the pointer has rested on its widget for the style's delay" {
    var style = testing.style();
    style.tooltip_delay = .fromMilliseconds(40);
    var ui: Ui = .init(std.testing.allocator, style);
    defer ui.deinit();
    var state: InputState = .{};
    // Steps of 16.67 ms: on the button from the second, it has rested 0, 16.7, 33.3 and then 50 ms,
    // past the 40. Moved off for a step, it starts again from nothing.
    const on = [_]bool{ false, true, true, true, true, false, true };
    const shown = [_]bool{ false, false, false, false, true, false, false };
    for (on, shown) |over, expected| {
        state.beginFrame();
        if (over) testing.moveTo(&state, 40, 40) else testing.moveTo(&state, 300, 300);
        _ = testing.stepButton(&ui, &state, true);
        // The window, the button and its glyphs, then the tooltip's box and its glyph.
        try std.testing.expectEqual(@as(usize, if (expected) 6 else 4), ui.quads.items.len);
    }
}

test "the pointer is found in the canvas's pixels, whatever their ratio to the cursor's coordinates" {
    // Content scale 1.5 on both: the window's button is from (28, 28) to (68, 59.2) points, its center
    // at (48, 43.6) points, 72 by 65.4 pixels in.
    const view: screen.View = .{ .size = .{ .width = 1200, .height = 900 }, .content_scale = 1.5 };
    const center_pixel: math.Vec2f = .{ .x = 72, .y = 65.4 };
    // As on Windows or X11, where a cursor's coordinates are pixels, and as on a Mac, where they are
    // points and the pixel is 1.5 times further.
    for ([_]f32{ 1, 1.5 }) |pixels_per_coordinate| {
        var ui: Ui = .init(std.testing.allocator, testing.style());
        defer ui.deinit();
        var state: InputState = .{};
        testing.moveTo(&state, center_pixel.x / pixels_per_coordinate, center_pixel.y / pixels_per_coordinate);
        var clicked = false;
        for (0..2) |step| {
            state.beginFrame();
            if (step == 1) {
                testing.click(&state, .press);
                testing.click(&state, .release);
            }
            const cursor = state.input().cursorPosition();
            ui.beginAt(state.input(), view, .{ .x = cursor.x * pixels_per_coordinate, .y = cursor.y * pixels_per_coordinate }, testing.time_step);
            ui.window("##w", .{ .anchor = .top_left, .offset = .{ .x = 16, .y = -16 } });
            clicked = ui.button("AA", .{});
            ui.endWindow();
            ui.end();
        }
        try std.testing.expect(clicked);
    }
}

test "a press on a window is held back from the game's input until the button is up" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    _ = testing.stepButton(&ui, &state, true);

    // Pressed on the window's padding, beside the button: no widget's, still the UI's.
    state.beginFrame();
    testing.moveTo(&state, 20, 20);
    testing.click(&state, .press);
    _ = testing.stepButton(&ui, &state, true);
    try std.testing.expect(!ui.input().wasMouseButtonPressed(.left));
    try std.testing.expect(!ui.input().isMouseButtonDown(.left));
    // Held, and dragged off the window: still not the game's.
    state.beginFrame();
    testing.moveTo(&state, 300, 300);
    _ = testing.stepButton(&ui, &state, true);
    try std.testing.expect(!ui.input().isMouseButtonDown(.left));
    // Its release is not the game's either: the game never saw it go down.
    state.beginFrame();
    testing.click(&state, .release);
    _ = testing.stepButton(&ui, &state, true);
    try std.testing.expect(!ui.input().wasMouseButtonReleased(.left));
    // The next press, off every window, is the game's, held while it is dragged over one.
    state.beginFrame();
    testing.click(&state, .press);
    _ = testing.stepButton(&ui, &state, true);
    try std.testing.expect(ui.input().wasMouseButtonPressed(.left));
    state.beginFrame();
    testing.moveTo(&state, 20, 20);
    _ = testing.stepButton(&ui, &state, true);
    try std.testing.expect(ui.input().isMouseButtonDown(.left));
    state.beginFrame();
    testing.click(&state, .release);
    _ = testing.stepButton(&ui, &state, true);
    try std.testing.expect(ui.input().wasMouseButtonReleased(.left));
}

test "the wheel over a window is the UI's, and the cursor always the game's" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    _ = testing.stepButton(&ui, &state, true);
    state.beginFrame();
    testing.moveTo(&state, 20, 20);
    state.apply(.{ .scrolled = .{ .window = testing.window_handle, .delta = .{ .x = 0, .y = 3 } } });
    _ = testing.stepButton(&ui, &state, true);
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, ui.input().scrollDelta());
    try std.testing.expectEqual(math.Vec2f{ .x = 20, .y = 20 }, ui.input().cursorPosition());
    state.beginFrame();
    testing.moveTo(&state, 300, 300);
    state.apply(.{ .scrolled = .{ .window = testing.window_handle, .delta = .{ .x = 0, .y = 3 } } });
    _ = testing.stepButton(&ui, &state, true);
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 3 }, ui.input().scrollDelta());
}

test "the window drawn last takes the pointer from one beneath it" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    var clicks: [2]bool = undefined;
    for (0..3) |step| {
        state.beginFrame();
        if (step == 1) {
            testing.moveTo(&state, 40, 40);
            testing.click(&state, .press);
            testing.click(&state, .release);
        }
        testing.begin(&ui, state.input(), testing.view);
        // Two windows in one place, each a button in the same spot.
        for ([_][]const u8{ "##under", "##over" }, &clicks) |title, *clicked| {
            ui.window(title, .{ .anchor = .top_left, .offset = .{ .x = 16, .y = -16 } });
            clicked.* = ui.button("AA", .{});
            ui.endWindow();
        }
        ui.end();
        if (step == 1) try std.testing.expectEqualSlices(bool, &.{ false, true }, &clicks);
    }
}

test "text is formatted at any length, past what a fixed buffer holds" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    const many: [300]u8 = @splat('A');
    testing.begin(&ui, state.input(), testing.view);
    ui.window("##w", .{});
    ui.text("{s}{d}", .{ &many, 7 });
    ui.endWindow();
    ui.end();
    // The window, 300 A's, and the 7 the font lacks, drawn as '?'.
    try std.testing.expectEqual(@as(usize, 1 + 300 + 1), ui.quads.items.len);
}

test "a text is drawn in the style's color, or in the one it is given" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    const red = math.Color.fromSrgb8(220, 40, 40, 255);
    testing.begin(&ui, state.input(), testing.view);
    ui.window("##w", .{});
    ui.text("A", .{});
    ui.textColored(red, "A", .{});
    ui.endWindow();
    ui.end();
    // The window, then each "A"'s glyph.
    try std.testing.expectEqual(@as(usize, 3), ui.quads.items.len);
    try std.testing.expectEqual(ui.style.text_color, ui.quads.items[1].tint);
    try std.testing.expectEqual(red, ui.quads.items[2].tint);
}

test "a label is kept at its point of the world as the camera shows it, by its anchor, and takes no input" {
    const Orthographic = @import("../camera/Orthographic.zig");
    // One world unit a pixel, centered on the world's origin: the origin is at pixel (400, 300) of an
    // 800 by 600 canvas, counted from its top-left.
    var view = Orthographic.init(.{ .projection = .{ .fixed_scale = 1 } });
    view.setTransform(.fromTransform2D(.identity));
    const camera: Camera = .{ .orthographic = view };
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    var clicked = false;
    for (0..2) |step| {
        state.beginFrame();
        if (step == 1) {
            // The pointer pressing on the button of a second label, whose top-left is at world (100, 0).
            testing.moveTo(&state, 510, 310);
            testing.click(&state, .press);
        }
        testing.begin(&ui, state.input(), testing.view);
        ui.label(camera, .{ .x = 0, .y = 0 }, .{ .anchor = .bottom, .offset = .{ .x = 0, .y = 8 } });
        ui.text("AA", .{});
        _ = ui.button("A", .{});
        ui.endLabel();
        ui.label(camera, .{ .x = 100, .y = 0 }, .{ .anchor = .top_left });
        clicked = ui.button("A", .{});
        ui.endLabel();
        ui.end();
    }
    // "AA"'s two glyphs, the button's rectangle and its glyph; then the second label's button and its
    // glyph.
    try std.testing.expectEqual(@as(usize, 6), ui.quads.items.len);
    // "AA" (16 by 19.2 points) over the button (32 by 31.2), 6 apart: 56.4 tall and 32 wide, its
    // bottom's middle 8 points over (400, 300). Its top-left is (384, 235.6), "AA"'s first glyph's ink
    // 8 points wide from there, its baseline 14.4 below the top: the glyph centered on (388, 250 - 5.6)
    // from the top, which is 600 - 244.4 pixels up.
    const glyph = ui.quads.items[0].transform.position;
    try std.testing.expectApproxEqAbs(@as(f32, 388), glyph.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 600 - 244.4), glyph.y, 1e-3);
    // The press on the second label's button is the game's, and the button is never clicked.
    try std.testing.expect(!clicked);
    try std.testing.expect(ui.input().wasMouseButtonPressed(.left));
}

test "slots in a grid are clicked by their index, a row of them side by side, a count over each" {
    const asset = @import("asset");
    const layout: asset.AtlasLayout = .{
        .frames = &.{.{ .filename = "spear", .frame = .{ .x = 0, .y = 0, .w = 16, .h = 32 } }},
        .meta = .{ .image = "p.png", .size = .{ .w = 32, .h = 32 } },
    };
    const atlas: core.Assets.Atlas = .{ .page = .next(), .layout = &layout, .pixels_per_unit = 1, .filter = .nearest };
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    var clicked: ?u32 = null;
    for (0..2) |step| {
        state.beginFrame();
        if (step == 1) {
            // The window's top-left is at (0, 0); the second slot starts 12 + 48 + 6 points in.
            testing.moveTo(&state, 12 + 48 + 6 + 1, 13);
            testing.click(&state, .press);
            testing.click(&state, .release);
        }
        testing.begin(&ui, state.input(), testing.view);
        ui.window("##bag", .{ .anchor = .top_left });
        ui.grid(2);
        for (0..3) |index| {
            if (ui.slot(@intCast(index), .{ .atlas = atlas, .sprite = 0, .count = 3 }, .{})) clicked = @intCast(index);
        }
        ui.endGrid();
        ui.endWindow();
        ui.end();
    }
    try std.testing.expectEqual(@as(?u32, 1), clicked);
    // The window, then each slot and its sprite: the third slot a row below the first.
    try testing.expectQuad(ui.quads.items[5], .{ .x = 36, .y = 600 - (12 + 48 + 6 + 24) }, .{ .x = 48, .y = 48 });
    // A slot's sprite fits its 36-point room keeping its shape: 18 by 36, from a 16 by 32 sprite.
    try testing.expectQuad(ui.quads.items[2], .{ .x = 36, .y = 600 - 36 }, .{ .x = 18, .y = 36 });
    // Each count drawn over the window after it, its "?" (the font has no 3) 6 points in from its
    // slot's bottom-right: its box an advance of 6.4 wide, from 54 - 6.4, its ink 8 wide from there.
    try std.testing.expectEqual(@as(usize, 1 + 3 * 2 + 3), ui.quads.items.len);
    try std.testing.expectApproxEqAbs(@as(f32, 54 - 6.4 + 4), ui.quads.items[7].transform.position.x, 1e-3);
}

test "a tooltip holds any widgets, by the pointer and kept on the canvas, while its widget is hovered" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    // A window at the top-right, 16 points in: its button "AA" from (732, 28) to (772, 59.2).
    for (0..3) |step| {
        state.beginFrame();
        if (step == 1) testing.moveTo(&state, 760, 40);
        if (step == 2) testing.moveTo(&state, 300, 300);
        testing.begin(&ui, state.input(), testing.view);
        ui.window("##w", .{ .anchor = .top_right, .offset = .{ .x = -16, .y = -16 } });
        _ = ui.button("AA", .{});
        if (ui.beginTooltip(.{})) {
            ui.text("A", .{});
            if (ui.button("AA##in", .{})) return error.TestUnexpectedResult; // a tooltip takes no input
            ui.endTooltip();
        }
        ui.endWindow();
        ui.end();
        switch (step) {
            // Not hovered on the step it appears: the window, the button and its glyphs.
            0, 2 => try std.testing.expectEqual(@as(usize, 4), ui.quads.items.len),
            1 => {
                // Then the tooltip's box, its "A", the button in it and its glyphs.
                try std.testing.expectEqual(@as(usize, 4 + 1 + 1 + 3), ui.quads.items.len);
                // "A" and a button 40 wide, 6 apart, inside 12 by 6 of padding: 64 by 19.2 + 6 +
                // 31.2 + 12. Due 16 right and down of the pointer, from x 776 it would leave the
                // 800-wide canvas, so it is moved back to end at its edge.
                try testing.expectQuad(ui.quads.items[4], .{ .x = 800 - 32, .y = 600 - (56 + 34.2) }, .{ .x = 64, .y = 68.4 });
            },
            else => unreachable,
        }
    }
}

test "a tooltip wraps its text at its words to its greatest width" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    for (0..2) |_| {
        testing.moveTo(&state, 40, 40);
        testing.begin(&ui, state.input(), testing.view);
        ui.window("##w", .{ .anchor = .top_left, .offset = .{ .x = 16, .y = -16 } });
        _ = ui.button("AA", .{});
        if (ui.beginTooltip(.{ .max_width = 40 })) {
            ui.text("AA AA AA", .{});
            ui.endTooltip();
        }
        ui.endWindow();
        ui.end();
    }
    // 16 points inside its padding: one "AA" to a line, three lines of 19.2.
    try testing.expectQuad(ui.quads.items[4], .{ .x = 56 + 20, .y = 600 - (56 + (3 * 19.2 + 12) / 2.0) }, .{ .x = 40, .y = 3 * 19.2 + 12 });
}

test "a box after a tooltip is known by the same place whether the tooltip shows or not" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    var hovered = false;
    // Over the button the step before, so its tooltip shows in the step the box is pointed at.
    for ([_]f32{ 40, 40, 100 }) |x| {
        state.beginFrame();
        testing.moveTo(&state, x, 40);
        testing.begin(&ui, state.input(), testing.view);
        ui.window("##w", .{ .anchor = .top_left, .offset = .{ .x = 16, .y = -16 } });
        ui.row();
        _ = ui.button("AA", .{});
        ui.tooltip("A", .{});
        ui.open(.{ .layout = .{ .width = .{ .fixed = 40 }, .height = .{ .fixed = 30 } }, .background = .{ .color = .white } });
        hovered = ui.isHovered();
        ui.close();
        ui.endRow();
        ui.endWindow();
        ui.end();
    }
    try std.testing.expect(hovered);
}

/// A style whose slots are hexagons, drawn without art.
fn hexagonStyle() Style {
    var style = testing.style();
    style.slot_shape = .hexagon_flat;
    return style;
}

test "a hexagonal slot is clicked inside its hexagon, and its box's corners are the game's" {
    var ui: Ui = .init(std.testing.allocator, hexagonStyle());
    defer ui.deinit();
    var state: InputState = .{};
    // On the canvas's own flow, from (0, 0) to (48, 24√3): its top-left corner is outside the hexagon,
    // its middle inside.
    for ([_]math.Vec2f{ .{ .x = 3, .y = 3 }, .{ .x = 24, .y = 20 } }, [_]bool{ false, true }) |at, inside| {
        var clicked = false;
        for (0..2) |step| {
            state.beginFrame();
            if (step == 1) {
                testing.moveTo(&state, at.x, at.y);
                testing.click(&state, .press);
                testing.click(&state, .release);
            }
            testing.begin(&ui, state.input(), testing.view);
            if (ui.slot(0, null, .{})) clicked = true;
            ui.end();
        }
        try std.testing.expectEqual(inside, clicked);
        try std.testing.expectEqual(!inside, ui.input().wasMouseButtonPressed(.left));
    }
    // Drawn as three rectangles across its pairs of opposite edges: each half its width by its
    // height, turned by 0 and ±60°, about its center.
    try std.testing.expectEqual(@as(usize, 3), ui.quads.items.len);
    const height: f32 = 24 * @sqrt(3.0);
    for (ui.quads.items, [_]f32{ 0, std.math.pi / 3.0, -std.math.pi / 3.0 }) |quad, rotation| {
        try testing.expectQuad(quad, .{ .x = 24, .y = 600 - height / 2 }, .{ .x = 24, .y = height });
        try std.testing.expectApproxEqAbs(rotation, quad.transform.rotation, 1e-6);
    }
}

test "a round slot is clicked inside its circle, its box's corners the game's, and drawn cut to it" {
    var style = testing.style();
    style.slot_shape = .ellipse;
    var ui: Ui = .init(std.testing.allocator, style);
    defer ui.deinit();
    var state: InputState = .{};
    // On the canvas's own flow, from (0, 0) to (48, 48), a circle of 24 about (24, 24): (6, 6) is
    // 18√2 ≈ 25.5 from its center, outside it and inside its box; (10, 24) inside it.
    for ([_]math.Vec2f{ .{ .x = 6, .y = 6 }, .{ .x = 10, .y = 24 } }, [_]bool{ false, true }) |at, inside| {
        var clicked = false;
        for (0..2) |step| {
            state.beginFrame();
            if (step == 1) {
                testing.moveTo(&state, at.x, at.y);
                testing.click(&state, .press);
                testing.click(&state, .release);
            }
            testing.begin(&ui, state.input(), testing.view);
            if (ui.slot(0, null, .{})) clicked = true;
            ui.end();
        }
        try std.testing.expectEqual(inside, clicked);
        try std.testing.expectEqual(!inside, ui.input().wasMouseButtonPressed(.left));
    }
    // One quad over its box, cut by the renderer to the ellipse inscribed in it, filled.
    try std.testing.expectEqual(@as(usize, 1), ui.quads.items.len);
    try testing.expectQuad(ui.quads.items[0], .{ .x = 24, .y = 600 - 24 }, .{ .x = 48, .y = 48 });
    try std.testing.expectEqual(Renderer2D.Quad.Coverage{ .ellipse = .{} }, ui.quads.items[0].coverage);
}

/// A box "card" on the canvas from (0, 0) to (`width`, `height`), holding "A", interactive as `how`
/// says and moving by `motion`, with no background unless `color`; then a box that is not interactive
/// when `plain_after`.
const Card = struct {
    width: f32 = 96,
    height: f32 = 96,
    how: ?Interact = .{},
    motion: ?Style.Motion = null,
    color: ?math.Color = null,
    shown: bool = true,
    plain_after: bool = false,
};

/// One step of `card`, the pointer at (`x`, `y`), the left button as `action` says: its state, read
/// once it is closed — or the plain box's after it.
fn stepCard(ui: *Ui, state: *InputState, card: Card, x: f32, y: f32, action: ?Input.KeyAction) State {
    state.beginFrame();
    testing.moveTo(state, x, y);
    if (action) |pressed| testing.click(state, pressed);
    testing.begin(ui, state.input(), testing.view);
    ui.open(.{
        .id = "card",
        .layout = .{ .width = .{ .fixed = card.width }, .height = .{ .fixed = card.height } },
        .background = if (card.color) |color| .{ .color = color } else null,
        .interact = card.how,
        .motion = card.motion,
        .shown = card.shown,
    });
    ui.text("A", .{});
    ui.close();
    var got = ui.lastState();
    if (card.plain_after) {
        ui.open(.{ .layout = .{ .width = .{ .fixed = 10 }, .height = .{ .fixed = 10 } } });
        ui.close();
        got = ui.lastState();
    }
    ui.end();
    return got;
}

test "an interactive hexagonal box with no background is pressed and clicked inside its hexagon, held back from the game, and its box's corners are the game's" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    // From (0, 0) to (96, 48√3): its middle inside its hexagon, (4, 4) in its box's corner outside.
    const card: Card = .{ .height = 48 * @sqrt(3.0), .how = .{ .shape = .hexagon_flat } };
    try std.testing.expectEqual(State{}, stepCard(&ui, &state, card, 48, 40, null)); // appears
    try std.testing.expectEqual(State{ .hovered = true }, stepCard(&ui, &state, card, 48, 40, null));
    try std.testing.expectEqual(State{ .hovered = true, .pressed = true }, stepCard(&ui, &state, card, 48, 40, .press));
    try std.testing.expect(!ui.input().wasMouseButtonPressed(.left) and !ui.input().isMouseButtonDown(.left));
    try std.testing.expectEqual(State{ .hovered = true, .clicked = true }, stepCard(&ui, &state, card, 48, 40, .release));
    try std.testing.expect(!ui.input().wasMouseButtonReleased(.left));
    // In its box's corner: neither hovered nor pressed, and the press is the game's.
    try std.testing.expectEqual(State{}, stepCard(&ui, &state, card, 4, 4, .press));
    try std.testing.expect(ui.input().wasMouseButtonPressed(.left));
    try std.testing.expectEqual(State{}, stepCard(&ui, &state, card, 4, 4, .release));
    try std.testing.expect(ui.input().wasMouseButtonReleased(.left));
}

/// One step of a card on the canvas, 200 by 200 from (0, 0), interactive, holding a button "AA" at its
/// top-left (from (0, 0) to (40, 31.2)), the pointer at (`x`, `y`) and the left button as `action`:
/// what the card and the button answered.
fn stepCardWithButton(ui: *Ui, state: *InputState, x: f32, y: f32, action: ?Input.KeyAction) struct { card: State, button: bool } {
    state.beginFrame();
    testing.moveTo(state, x, y);
    if (action) |a| testing.click(state, a);
    testing.begin(ui, state.input(), testing.view);
    ui.open(.{ .id = "card", .layout = .{ .width = .{ .fixed = 200 }, .height = .{ .fixed = 200 } }, .interact = .{} });
    const clicked = ui.button("AA", .{});
    ui.close();
    const card = ui.lastState();
    ui.end();
    return .{ .card = card, .button = clicked };
}

test "a button inside an interactive box is pressed and clicked, and the box is not" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    _ = stepCardWithButton(&ui, &state, 20, 15, null);
    _ = stepCardWithButton(&ui, &state, 20, 15, .press);
    const released = stepCardWithButton(&ui, &state, 20, 15, .release);
    try std.testing.expect(released.button);
    try std.testing.expectEqual(State{}, released.card);
    // Beside the button, on the card alone: the card answers.
    _ = stepCardWithButton(&ui, &state, 100, 100, .press);
    const beside = stepCardWithButton(&ui, &state, 100, 100, .release);
    try std.testing.expect(!beside.button);
    try std.testing.expectEqual(State{ .hovered = true, .clicked = true }, beside.card);
}

test "a hexagon without art in a box of another proportion is drawn as the regular hexagon the box holds" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    testing.begin(&ui, state.input(), testing.view);
    ui.open(.{ .layout = .{ .width = .{ .fixed = 200 }, .height = .{ .fixed = 50 } }, .background = .{ .color = .white }, .interact = .{ .shape = .hexagon_flat } });
    ui.close();
    ui.end();
    // 50 tall holds a regular hexagon 100/√3 wide: each rectangle half that wide by 50, about the
    // box's center (100, 25) — none reaching past the box's top and bottom when turned.
    const width: f32 = 50.0 * 2.0 / @sqrt(3.0);
    try std.testing.expectEqual(@as(usize, 3), ui.quads.items.len);
    for (ui.quads.items) |quad| try testing.expectQuad(quad, .{ .x = 100, .y = 600 - 25 }, .{ .x = width / 2, .y = 50 });
}

test "an interactive round box's corners are the game's, and its background is drawn cut to its ellipse" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    // An ellipse of 40 by 20 about (40, 20): (6, 6) is outside it, (10, 20) inside.
    const card: Card = .{ .width = 80, .height = 40, .how = .{ .shape = .ellipse }, .color = .white };
    _ = stepCard(&ui, &state, card, 6, 6, null);
    try std.testing.expectEqual(State{}, stepCard(&ui, &state, card, 6, 6, .press));
    try std.testing.expect(ui.input().wasMouseButtonPressed(.left));
    _ = stepCard(&ui, &state, card, 6, 6, .release);
    _ = stepCard(&ui, &state, card, 10, 20, .press);
    try std.testing.expect(!ui.input().wasMouseButtonPressed(.left));
    try std.testing.expectEqual(State{ .hovered = true, .clicked = true }, stepCard(&ui, &state, card, 10, 20, .release));
    // One quad over its box, cut by the renderer to the ellipse inscribed in it; then its "A".
    try std.testing.expectEqual(@as(usize, 2), ui.quads.items.len);
    try testing.expectQuad(ui.quads.items[0], .{ .x = 40, .y = 600 - 20 }, .{ .x = 80, .y = 40 });
    try std.testing.expectEqual(Renderer2D.Quad.Coverage{ .ellipse = .{} }, ui.quads.items[0].coverage);
}

test "a disabled interactive box is hovered and never pressed or clicked, the press still the UI's" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    const card: Card = .{ .how = .{ .enabled = false } };
    _ = stepCard(&ui, &state, card, 48, 48, null);
    try std.testing.expectEqual(State{ .hovered = true }, stepCard(&ui, &state, card, 48, 48, .press));
    try std.testing.expect(!ui.input().wasMouseButtonPressed(.left));
    try std.testing.expectEqual(State{ .hovered = true }, stepCard(&ui, &state, card, 48, 48, .release));
}

test "an interactive box eases by its motion: hovered, drawn moved with what it holds and met where it rests; selected; idle alone without interact" {
    const motion: Style.Motion = .{
        .idle = .{ .offset = .{ .x = 0, .y = -4 } },
        .hovered = .{ .offset = .{ .x = 0, .y = 20 }, .scale = 1.2 },
        .selected = .{ .offset = .{ .x = 0, .y = 5 } },
        .easing = .{ .spring = .{ .frequency = 8, .damping_ratio = 1 } },
    };
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    // At rest, away from it: its "A" where it is laid out.
    var card: Card = .{ .how = null, .color = .white };
    _ = stepCard(&ui, &state, card, 300, 300, null);
    const glyph_at_rest = ui.quads.items[1].transform.position;
    // Near its bottom edge: risen 20 and grown to 115.2, it is drawn from y −29.6 to 85.6 — above the
    // pointer, which meets it where it rests and keeps it hovered.
    card.how = .{};
    card.motion = motion;
    var got: State = .{};
    for (0..60) |_| got = stepCard(&ui, &state, card, 48, 90, null);
    try std.testing.expect(got.hovered);
    try testing.expectQuad(ui.quads.items[0], .{ .x = 48, .y = 600 - 48 + 20 }, .{ .x = 115.2, .y = 115.2 });
    // Its "A" carried with it: 1.2 times as far from its center, and 20 up.
    const glyph = ui.quads.items[1].transform.position;
    try std.testing.expectApproxEqAbs(48 + (glyph_at_rest.x - 48) * 1.2, glyph.x, 1e-3);
    try std.testing.expectApproxEqAbs(552 + (glyph_at_rest.y - 552) * 1.2 + 20, glyph.y, 1e-3);
    // Selected, the pointer away: its selected pose.
    card.how = .{ .selected = true };
    for (0..60) |_| _ = stepCard(&ui, &state, card, 300, 300, null);
    try testing.expectQuad(ui.quads.items[0], .{ .x = 48, .y = 600 - 48 + 5 }, .{ .x = 96, .y = 96 });
    // Not interactive, the pointer on it: its idle pose alone, and no state.
    card.how = null;
    for (0..60) |_| got = stepCard(&ui, &state, card, 48, 48, null);
    try std.testing.expectEqual(State{}, got);
    try testing.expectQuad(ui.quads.items[0], .{ .x = 48, .y = 600 - 48 - 4 }, .{ .x = 96, .y = 96 });
}

test "a moving box hidden fades out in its motion's pose" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    var card: Card = .{ .how = null, .motion = .{ .idle = .{ .offset = .{ .x = 0, .y = 10 } } }, .color = .white };
    _ = stepCard(&ui, &state, card, 300, 300, null);
    // Six steps of the 200 ms transition, eased in and out: half faded, still 10 up.
    card.shown = false;
    for (0..6) |_| _ = stepCard(&ui, &state, card, 300, 300, null);
    try testing.expectQuad(ui.quads.items[0], .{ .x = 48, .y = 600 - 48 + 10 }, .{ .x = 96, .y = 96 });
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), ui.quads.items[0].tint.a, 1e-3);
}

test "the state after a box that is not interactive is all false" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    _ = stepCard(&ui, &state, .{}, 48, 48, null);
    try std.testing.expectEqual(State{ .hovered = true, .pressed = true }, stepCard(&ui, &state, .{}, 48, 48, .press));
    try std.testing.expectEqual(State{}, stepCard(&ui, &state, .{ .plain_after = true }, 48, 48, null));
}

test "a honeycomb puts every other column half a slot down, each slot its spacing from its neighbors" {
    var ui: Ui = .init(std.testing.allocator, hexagonStyle());
    defer ui.deinit();
    var state: InputState = .{};
    var clicked: ?u32 = null;
    // A slot is 48 wide and h = 24√3 tall. Slots sharing an edge are h + 6 apart center to center:
    // straight down, or 30° from across — (h + 6)·√3/2 across and (h + 6)/2 down.
    const height: f32 = 24 * @sqrt(3.0);
    const apart = height + 6;
    const across = apart * @sqrt(3.0) / 2;
    for (0..2) |step| {
        state.beginFrame();
        if (step == 1) {
            // Inside the first slot's box but outside its hexagon, and inside the second's hexagon:
            // the second is clicked, though the press meets the first first.
            testing.moveTo(&state, 58, 50);
            testing.click(&state, .press);
            testing.click(&state, .release);
        }
        testing.begin(&ui, state.input(), testing.view);
        ui.window("##bag", .{ .anchor = .top_left });
        ui.hexGrid(3);
        for (0..5) |index| {
            if (ui.slot(@intCast(index), null, .{})) clicked = @intCast(index);
        }
        ui.endGrid();
        ui.endWindow();
        ui.end();
    }
    try std.testing.expectEqual(@as(?u32, 1), clicked);
    // Each slot's first rectangle is centered on its box: the window's padding of 12, then its column
    // across and its row down, an odd column's half a step further.
    for (0..5) |index| {
        const column: f32 = @floatFromInt(index % 3);
        const line: f32 = @floatFromInt(index / 3);
        const down: f32 = if (index % 3 == 1) apart / 2 else 0;
        const center: math.Vec2f = .{ .x = 12 + 24 + column * across, .y = 12 + height / 2 + line * apart + down };
        try testing.expectQuad(ui.quads.items[1 + 3 * index], .{ .x = center.x, .y = 600 - center.y }, .{ .x = 24, .y = height });
    }
    // The window holds three columns across and, under the middle one, the second row half a step
    // down: 48 + 2 across, and h + 1.5 (h + 6), inside its padding.
    try testing.expectQuad(ui.quads.items[0], .{ .x = (48 + 2 * across + 24) / 2, .y = 600 - (height + 1.5 * apart + 24) / 2 }, .{ .x = 48 + 2 * across + 24, .y = height + 1.5 * apart + 24 });
}

/// A style whose slots rise 10 points and grow by a fifth under the pointer, settling within a second
/// and never overshooting.
fn liftingStyle() Style {
    var style = testing.style();
    style.slot_motion = .{
        .hovered = .{ .offset = .{ .x = 0, .y = 10 }, .scale = 1.2 },
        .easing = .{ .spring = .{ .frequency = 8, .damping_ratio = 1 } },
    };
    return style;
}

/// `steps` steps of a row of two empty slots on the canvas, from (0, 0) and (54, 0), the pointer at
/// (`x`, `y`); the first selected when `selected`.
fn stepSlots(ui: *Ui, state: *InputState, x: f32, y: f32, selected: bool, steps: usize) void {
    for (0..steps) |_| {
        state.beginFrame();
        testing.moveTo(state, x, y);
        testing.begin(ui, state.input(), testing.view);
        ui.row();
        _ = ui.slot(0, null, .{ .selected = selected });
        _ = ui.slot(1, null, .{});
        ui.endRow();
        ui.end();
    }
}

test "a hovered slot eases to its style's pose, drawn over its neighbors, where it rests still meeting the pointer" {
    var ui: Ui = .init(std.testing.allocator, liftingStyle());
    defer ui.deinit();
    var state: InputState = .{};
    // Near the first slot's bottom edge: risen 10 and grown to 57.6, it is drawn from y −14.8 to 42.8,
    // above the pointer, which still meets the slot where it rests and keeps it risen.
    stepSlots(&ui, &state, 24, 44, false, 60);
    try std.testing.expectEqual(@as(usize, 2), ui.quads.items.len);
    // The second slot first, at rest; then the first over it, its center 10 points up.
    try testing.expectQuad(ui.quads.items[0], .{ .x = 54 + 24, .y = 600 - 24 }, .{ .x = 48, .y = 48 });
    try testing.expectQuad(ui.quads.items[1], .{ .x = 24, .y = 600 - 24 + 10 }, .{ .x = 57.6, .y = 57.6 });
    // Away from both, it settles back where it rests, in its place in the row.
    stepSlots(&ui, &state, 300, 300, false, 60);
    try testing.expectQuad(ui.quads.items[0], .{ .x = 24, .y = 600 - 24 }, .{ .x = 48, .y = 48 });
}

test "a hovered slot leans toward the pointer, and a selected one takes its style's selected pose" {
    var style = liftingStyle();
    style.slot_motion.tilt = 0.2;
    style.slot_motion.selected = style.slot_motion.hovered;
    var ui: Ui = .init(std.testing.allocator, style);
    defer ui.deinit();
    var state: InputState = .{};
    // Two thirds of the way from its center to its right edge: leaning two thirds of 0.2, clockwise.
    stepSlots(&ui, &state, 40, 24, false, 60);
    try std.testing.expectApproxEqAbs(@as(f32, -0.2 * 2.0 / 3.0), ui.quads.items[1].transform.rotation, 1e-3);
    // Selected and the pointer away: risen still, eased back upright.
    stepSlots(&ui, &state, 300, 300, true, 60);
    try testing.expectQuad(ui.quads.items[1], .{ .x = 24, .y = 600 - 24 + 10 }, .{ .x = 57.6, .y = 57.6 });
    try std.testing.expectApproxEqAbs(@as(f32, 0), ui.quads.items[1].transform.rotation, 1e-3);
}

test "a hovered button eases to its style's pose, its label moving with it" {
    var style = testing.style();
    style.button_motion = .{ .hovered = .{ .scale = 1.5 }, .easing = .{ .spring = .{ .frequency = 8, .damping_ratio = 1 } } };
    var ui: Ui = .init(std.testing.allocator, style);
    defer ui.deinit();
    var state: InputState = .{};
    var rest_glyph: f32 = 0;
    for (0..60) |step| {
        state.beginFrame();
        testing.moveTo(&state, 40, 40);
        _ = testing.stepButton(&ui, &state, true);
        if (step == 0) rest_glyph = ui.quads.items[2].transform.position.x;
    }
    // The button from (28, 28) to (68, 59.2), centered on (48, 43.6): half again as large about it,
    // and its first glyph half again as far from that center.
    try testing.expectQuad(ui.quads.items[1], .{ .x = 48, .y = 600 - 43.6 }, .{ .x = 60, .y = 46.8 });
    try std.testing.expectApproxEqAbs(48 + (rest_glyph - 48) * 1.5, ui.quads.items[2].transform.position.x, 1e-3);
}

test "a style whose motions never move keeps nothing for them" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    stepSlots(&ui, &state, 24, 24, true, 3);
    try std.testing.expectEqual(@as(u32, 0), ui.animations.count());
    try testing.expectQuad(ui.quads.items[0], .{ .x = 24, .y = 600 - 24 }, .{ .x = 48, .y = 48 });
}

test "an element the game animates eases toward its pose from rest, carrying what it holds, met where it rests" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    var hovered = false;
    var glyph_rise: [2]f32 = undefined;
    // A curve of four steps: a quarter of the way up after one, halfway after two.
    const easing: Easing = .{ .timed = .{ .duration = .fromNanoseconds(4 * 16_666_667), .curve = .linear } };
    for (0..2) |step| {
        testing.moveTo(&state, 10, 25);
        testing.begin(&ui, state.input(), testing.view);
        ui.open(.{ .id = "card", .layout = .{ .width = .{ .fixed = 40 }, .height = .{ .fixed = 30 } }, .background = .{ .color = .white } });
        hovered = ui.isHovered();
        ui.text("A", .{});
        ui.close();
        ui.animate(.{ .offset = .{ .x = 0, .y = 20 } }, easing);
        ui.end();
        glyph_rise[step] = ui.quads.items[1].transform.position.y;
    }
    // The box from (0, 0) to (40, 30) drawn 10 up, its text with it; the pointer at y 25 meets it where
    // it rests, though it is drawn from y −10 to 20.
    try testing.expectQuad(ui.quads.items[0], .{ .x = 20, .y = 600 - 15 + 10 }, .{ .x = 40, .y = 30 });
    // Its text rose with it: 5 points between a quarter of the way and half.
    try std.testing.expectApproxEqAbs(@as(f32, 5), glyph_rise[1] - glyph_rise[0], 1e-3);
    try std.testing.expect(hovered);
}

/// One step of a window at the canvas's bottom holding "AA", 40 by 43.2, shown or not; and another,
/// "##late", first declared hidden.
fn stepSliding(ui: *Ui, state: *InputState, shown: bool) void {
    defer state.beginFrame();
    testing.begin(ui, state.input(), testing.view);
    ui.window("##bar", .{ .anchor = .bottom, .shown = shown });
    ui.text("AA", .{});
    ui.endWindow();
    ui.window("##late", .{ .anchor = .top, .shown = false });
    ui.text("AA", .{});
    ui.endWindow();
    ui.end();
}

test "a window hidden eases toward its anchor's edge and fades, taking no input, then is gone" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    // First shown: in place at once, its center 21.6 up from the bottom. The one first hidden: gone.
    stepSliding(&ui, &state, true);
    try std.testing.expectEqual(@as(usize, 3), ui.quads.items.len);
    try testing.expectQuad(ui.quads.items[0], .{ .x = 400, .y = 21.6 }, .{ .x = 40, .y = 43.2 });
    const opaque_alpha = ui.quads.items[0].tint.a;
    // Hidden, from the step after — a widget answers by where it was the step before — a press on it
    // is the game's.
    testing.moveTo(&state, 400, 600 - 21.6);
    stepSliding(&ui, &state, false);
    testing.click(&state, .press);
    stepSliding(&ui, &state, false);
    try std.testing.expect(ui.input().wasMouseButtonPressed(.left));
    testing.click(&state, .release);
    // Six 60ths of a second make half of the 200 ms, and half eased in and out is half: moved down by
    // half its height and its offset of 0, half as opaque, glyphs too.
    for (0..4) |_| stepSliding(&ui, &state, false);
    try testing.expectQuad(ui.quads.items[0], .{ .x = 400, .y = 21.6 - 21.6 }, .{ .x = 40, .y = 43.2 });
    try std.testing.expectApproxEqAbs(opaque_alpha / 2, ui.quads.items[0].tint.a, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), ui.quads.items[1].tint.a, 1e-3);
    // The rest of the way, and it is gone, what it holds not drawn — and stays gone.
    for (0..7) |_| stepSliding(&ui, &state, false);
    try std.testing.expectEqual(@as(usize, 0), ui.quads.items.len);
    for (0..10) |_| {
        stepSliding(&ui, &state, false);
        try std.testing.expectEqual(@as(usize, 0), ui.quads.items.len);
    }
    // Shown again, it is on its way back from where it went.
    stepSliding(&ui, &state, true);
    try std.testing.expectEqual(@as(usize, 3), ui.quads.items.len);
    try std.testing.expect(ui.quads.items[0].transform.position.y < 21.6 - 1);
}

test "a box hidden eases to its out pose, then is gone and what follows it moves up" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    for (0..14) |step| {
        testing.begin(&ui, state.input(), testing.view);
        ui.open(.{ .id = "bar", .layout = .{ .width = .{ .fixed = 40 }, .height = .{ .fixed = 30 } }, .background = .{ .color = .white }, .shown = step == 0, .out = .{ .scale = 0, .alpha = 0 } });
        ui.close();
        ui.open(.{ .layout = .{ .width = .{ .fixed = 40 }, .height = .{ .fixed = 30 } }, .background = .{ .color = .white } });
        ui.close();
        ui.end();
        // Halfway out after six steps of 200 ms: half its size, half as opaque — and, moving, drawn
        // after the box beside it.
        if (step == 6) {
            try testing.expectQuad(ui.quads.items[1], .{ .x = 20, .y = 600 - 15 }, .{ .x = 20, .y = 15 });
            try std.testing.expectApproxEqAbs(@as(f32, 0.5), ui.quads.items[1].tint.a, 1e-3);
        }
    }
    // Gone: the box after it laid out where it was.
    try std.testing.expectEqual(@as(usize, 1), ui.quads.items.len);
    try testing.expectQuad(ui.quads.items[0], .{ .x = 20, .y = 600 - 15 }, .{ .x = 40, .y = 30 });
}

test "a follower is drawn at its point, takes no press, and may start where another element is" {
    var style = testing.style();
    style.follower_easing = .{ .spring = .{ .frequency = 4, .damping_ratio = 1 } };
    var ui: Ui = .init(std.testing.allocator, style);
    defer ui.deinit();
    var state: InputState = .{};
    var from: ?math.AABB2f = null;
    // A slot from (0, 0) to (48, 48), clicked at (40, 40): its center is at (24, 24).
    for (0..122) |step| {
        state.beginFrame();
        testing.moveTo(&state, 40, 40);
        if (step == 1) testing.click(&state, .press);
        if (step == 2) testing.click(&state, .release);
        testing.begin(&ui, state.input(), testing.view);
        if (ui.slot(0, null, .{})) from = ui.lastBounds();
        if (from != null) {
            ui.follower("hand", .{ .from = from });
            ui.open(.{ .layout = .{ .width = .{ .fixed = 20 }, .height = .{ .fixed = 20 } }, .background = .{ .color = .white } });
            ui.close();
            ui.endFollower();
        }
        ui.end();
        // On the step it appears, centered where the slot is; then eased to the pointer.
        if (step == 2) try testing.expectQuad(ui.quads.items[1], .{ .x = 24, .y = 600 - 24 }, .{ .x = 20, .y = 20 });
    }
    try testing.expectQuad(ui.quads.items[1], .{ .x = 40, .y = 600 - 40 }, .{ .x = 20, .y = 20 });
    // A point of its own, and its box takes no press: away from the slot, a press under it is the
    // game's.
    state.beginFrame();
    testing.moveTo(&state, 200, 200);
    for (0..2) |_| {
        testing.begin(&ui, state.input(), testing.view);
        ui.follower("pin", .{ .to = .{ .point = .{ .x = 200, .y = 200 } } });
        ui.open(.{ .layout = .{ .width = .{ .fixed = 20 }, .height = .{ .fixed = 20 } }, .background = .{ .color = .white } });
        ui.close();
        ui.endFollower();
        ui.end();
        testing.click(&state, .press);
    }
    try testing.expectQuad(ui.quads.items[0], .{ .x = 200, .y = 600 - 200 }, .{ .x = 20, .y = 20 });
    try std.testing.expect(ui.input().wasMouseButtonPressed(.left));
}

test "a progress bar fills its fraction of a window of a width, from the left" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    testing.begin(&ui, state.input(), testing.view);
    ui.window("##w", .{ .anchor = .top_left, .width = 124 });
    ui.progressBar(0.25, .{});
    ui.progressBar(std.math.nan(f32), .{});
    ui.endWindow();
    ui.window("##narrow", .{ .anchor = .bottom_left });
    ui.progressBar(1, .{});
    ui.endWindow();
    ui.end();
    // The window, the first bar's track and fill, the second's track alone.
    // 100 points of track inside 12 points of padding; a quarter filled, from x = 12 to 37.
    try std.testing.expectApproxEqAbs(@as(f32, 100), ui.quads.items[1].transform.scale.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 25), ui.quads.items[2].transform.scale.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 24.5), ui.quads.items[2].transform.position.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 100), ui.quads.items[3].transform.scale.x, 1e-4);
    // In a window fitting what it holds, a bar is its least width, the style's.
    try std.testing.expectApproxEqAbs(@as(f32, 160 + 24), ui.quads.items[4].transform.scale.x, 1e-4);
    try std.testing.expectEqual(@as(usize, 7), ui.quads.items.len);
}

// The scrolled window: no taller than 100 points, so its scroll area is 76 tall inside its padding,
// from y = 12 to 88, and 40 wide from x = 12. Its six buttons, 31.2 tall and 6 apart, hold
// 6 × 31.2 + 5 × 6 = 217.2 points, so it scrolls 141.2 at most; button k's top is 12 + 37.2k less
// the offset.

test "a scroll area cuts what it holds to its edges, and the wheel scrolls it no further than its end" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    _ = testing.stepScroll(&ui, &state);
    // Held to 100 points, where the short window fits its one button.
    try testing.expectQuad(ui.quads.items[0], .{ .x = 32, .y = 600 - 50 }, .{ .x = 64, .y = 100 });
    const short = ui.quads.items[ui.quads.items.len - 4];
    try std.testing.expectApproxEqAbs(@as(f32, 55.2), short.transform.scale.y, 1e-3);
    // A button's quads cut to the area's 76 points from y = 12; the window's own, to nothing.
    try std.testing.expectEqual(@as(?math.Recti, null), ui.quads.items[0].clip);
    const clip = ui.quads.items[1].clip.?;
    try std.testing.expectEqual(@as(i32, 12), clip.origin.y);
    try std.testing.expectEqual(@as(u32, 76), clip.size.height);
    // Three buttons reach into the area; the rest are cut off whole and draw nothing: the window,
    // two buttons and their labels, the third's top, then the short window, its button and label.
    try std.testing.expectEqual(@as(usize, 1 + 3 + 3 + 1 + 4), ui.quads.items.len);

    // A notch down over it: 48 points. The first button is cut off whole, the second starts 1.2 down.
    state.beginFrame();
    testing.moveTo(&state, 30, 50);
    testing.wheel(&state, -1);
    _ = testing.stepScroll(&ui, &state);
    try testing.expectQuad(ui.quads.items[1], .{ .x = 32, .y = 600 - (1.2 + 32.4) / 2.0 }, .{ .x = 40, .y = 31.2 });
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, ui.input().scrollDelta());

    // Ten more: held at its end, the last button's bottom at the area's.
    state.beginFrame();
    testing.wheel(&state, -10);
    _ = testing.stepScroll(&ui, &state);
    const last = ui.boxes.get(makeId(makeId(none, "##log"), "AA##5")).?;
    try std.testing.expectApproxEqAbs(@as(f32, 88), last.rect.max.y, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 56.8), last.rect.min.y, 1e-3);
    // Its bar along its right edge, drawn over it and under the short window declared after it:
    // 76 × 76 / 217.2 tall, at the bottom of the area.
    const bar = ui.quads.items[ui.quads.items.len - 5];
    try testing.expectQuad(bar, .{ .x = 52 - 2, .y = 600 - (88 - 76.0 * 76.0 / 217.2 / 2.0) }, .{ .x = 4, .y = 76.0 * 76.0 / 217.2 });

    // Back up past its start: held at it.
    state.beginFrame();
    testing.wheel(&state, 20);
    _ = testing.stepScroll(&ui, &state);
    try std.testing.expectApproxEqAbs(@as(f32, 12), ui.boxes.get(makeId(makeId(none, "##log"), "AA##0")).?.rect.min.y, 1e-3);

    // A step without it forgets its place.
    testing.begin(&ui, state.input(), testing.view);
    ui.end();
    try std.testing.expectEqual(@as(u32, 0), ui.scrolls.count());
}

test "a scroll area outside any window takes the wheel over it while it has more to show, and no press" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    // Down the canvas: an area 40 tall holding three lines of "AA", 3 × 19.2 + 2 × 6 = 69.6, so it
    // scrolls 29.6; then one holding a single line, from y = 40 to 80, with nothing to scroll.
    for (0..3) |step| {
        state.beginFrame();
        switch (step) {
            1 => {
                testing.moveTo(&state, 10, 10);
                testing.wheel(&state, -1);
                testing.click(&state, .press);
            },
            2 => {
                testing.moveTo(&state, 10, 60);
                testing.wheel(&state, -1);
            },
            else => {},
        }
        testing.begin(&ui, state.input(), testing.view);
        ui.scrollArea("feed", .{ .width = 100, .height = 40 });
        for (0..3) |_| ui.text("AA", .{});
        ui.endScrollArea();
        ui.scrollArea("quiet", .{ .width = 100, .height = 40 });
        ui.text("AA", .{});
        ui.endScrollArea();
        ui.end();
        switch (step) {
            1 => {
                try std.testing.expectApproxEqAbs(@as(f32, 29.6), ui.scrolls.get(makeId(canvas_id, "feed")).?.offset, 1e-3);
                try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, ui.input().scrollDelta());
                // It has no background: the press is the game's.
                try std.testing.expect(ui.input().wasMouseButtonPressed(.left));
            },
            2 => try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = -1 }, ui.input().scrollDelta()),
            else => {},
        }
    }
}

test "a widget is not clicked where its scroll area cuts it off" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    _ = testing.stepScroll(&ui, &state);
    // Half a notch: 24 points, the first button from y = -12 to 19.2, cut off above 12.
    state.beginFrame();
    testing.moveTo(&state, 30, 50);
    testing.wheel(&state, -0.5);
    _ = testing.stepScroll(&ui, &state);
    // Clicked at y = 8, on the button where it is cut off: the window's padding takes it.
    state.beginFrame();
    testing.moveTo(&state, 30, 8);
    testing.click(&state, .press);
    testing.click(&state, .release);
    try std.testing.expect(!testing.stepScroll(&ui, &state));
    try std.testing.expect(!ui.input().wasMouseButtonPressed(.left));
    // At y = 15, where it shows.
    state.beginFrame();
    testing.moveTo(&state, 30, 15);
    testing.click(&state, .press);
    testing.click(&state, .release);
    try std.testing.expect(testing.stepScroll(&ui, &state));
}

test "out of memory at any allocation goes without, never fails or leaks" {
    var state: InputState = .{};
    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = fail_index });
        var ui: Ui = .init(failing.allocator(), testing.style());
        defer ui.deinit();
        for (0..2) |_| {
            _ = testing.stepButton(&ui, &state, true);
            _ = testing.stepScroll(&ui, &state);
            testing.begin(&ui, state.input(), testing.view);
            ui.window("##more", .{ .width = 30 });
            ui.grid(2);
            for (0..3) |index| _ = ui.slot(@intCast(index), null, .{});
            ui.endGrid();
            ui.text("A{d} AA AA", .{12});
            ui.hexGrid(2);
            for (0..3) |index| _ = ui.slot(@intCast(index), null, .{});
            ui.endGrid();
            ui.endWindow();
            ui.window("##away", .{ .shown = false });
            ui.text("AA", .{});
            ui.endWindow();
            ui.follower("hand", .{ .from = ui.lastBounds() });
            ui.text("A", .{});
            ui.endFollower();
            ui.open(.{ .shown = false });
            ui.close();
            ui.animate(.{ .scale = 2 }, .{ .spring = .{ .frequency = 4, .damping_ratio = 1 } });
            ui.open(.{ .id = "card", .interact = .{ .shape = .ellipse }, .motion = .{ .idle = .{ .scale = 2 } } });
            ui.close();
            ui.end();
        }
        if (!failing.has_induced_failure) break;
    }
}
