//! A game's own UI: windows, text, buttons, icons, progress bars, item slots and tooltips, drawn on
//! the screen layer in the game's font and art (`Style`). Immediate-mode: each step the game says what
//! is on screen, and a button's call answers whether it was clicked — there is no widget tree to keep
//! in step with the game.
//!
//! ```zig
//! var ui: engine.ui.Ui = .init(allocator, .{ .font = try assets.loadFont(asset_names.inter) });
//! defer ui.deinit();
//!
//! // Each step, before the game reads its input:
//! try ui.begin(input, canvas);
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
//! bar the game opens with one — takes the pointer: a press there is the UI's, and `input()` is the
//! step's input with the presses and the wheel the UI took held back, and a button pressed on the UI
//! held back until it comes up, its release included — so a click on a panel is not an attack,
//! whatever the game reads from that input, its `Input.Actions` among it. Keys always pass: no widget
//! reads them.
//!
//! **Points, y down.** Boxes are laid out in points from the canvas's top-left — its pixels over the
//! display's content scale, so a UI reads the same size on any display; the pointer is found in the
//! same points. A window's `offset` is the screen layer's (points from its anchor, y up). Widgets are
//! known by the nearest window's title and their label: text after `##` in either is not shown, so
//! buttons "Use##1" and "Use##2" both read "Use".
//!
//! **A label is kept at a point of the world** (`label`): a name or a health bar over a head, laid out
//! as a window's contents are, with no panel, taking no input.
//!
//! Not supported yet: text fields and keyboard focus, scrolling and clipping, and dragging items
//! between slots.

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
/// The step's tooltip, formatted.
tooltip_text: std.ArrayList(u8) = .empty,
/// Each box of the last step, by id: where it was, and the root whose pointer it answers to.
boxes: std.AutoHashMapUnmanaged(Id, Remembered) = .empty,
/// The boxes that took the pointer in the last step — each drawn with a background — in the order
/// drawn.
takers: std.ArrayList(Remembered) = .empty,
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

const Remembered = struct {
    rect: math.AABB2f,
    root: Id,
};

/// What one step knows, from `begin` to `end`.
const Frame = struct {
    source: ?*const InputState = null,
    view: screen.View = .{ .size = .{ .width = 0, .height = 0 } },
    pointer: math.Vec2f = .{ .x = 0, .y = 0 },
    pointer_down: bool = false,
    pointer_pressed: bool = false,
    /// The root of the topmost box under the pointer that takes it, where the boxes were last step.
    hovered_root: Id = none,
    open: utils.BoundedArray(Open, Layout.max_depth) = .{},
    /// The box closed last — what `tooltip` asks about.
    last: Id = none,
    tooltip: bool = false,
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

    const Kind = enum { canvas, window, label, row, grid, grid_row, element, widget };

    const Grid = struct {
        columns: u32,
        /// Cells declared so far.
        count: u32 = 0,
    };
};

/// A box the game opens itself (`open`): how it is laid out, and what it draws.
pub const Element = struct {
    /// Known by this, hashed with its window's title; `null` is known by its place. A name keeps
    /// `isHovered` answering for it when what comes before it changes.
    id: ?[]const u8 = null,
    layout: Layout.Box = .{},
    /// Drawn behind what it holds; with one, it takes the pointer.
    background: ?Background = null,
    /// `false` lets the pointer through it and all it holds, to what is under them and to the game.
    takes_pointer: bool = true,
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
    self.tooltip_text.deinit(self.allocator);
    self.boxes.deinit(self.allocator);
    self.takers.deinit(self.allocator);
}

/// What `begin` fails with: asking `canvas` its size, its content scale and its window's.
pub const BeginError = core.WindowSystem.Canvas.Error;

/// Starts a step: `polled` is the step's input, as the game is handed it, and `canvas` the one the UI
/// is drawn on — sized from its pixels and the display's content scale, its pointer found in those
/// pixels (`Canvas.pixelAt`).
pub fn begin(self: *Ui, polled: Input, canvas: core.WindowSystem.Canvas) BeginError!void {
    const view: screen.View = .{ .size = try canvas.framebufferSize(), .content_scale = (try canvas.contentScale()).x };
    self.beginAt(polled, view, try canvas.pixelAt(polled.cursorPosition()));
}

/// `begin` on `view`, the pointer at `pointer_pixel` — in the output's pixels from its top-left.
fn beginAt(self: *Ui, polled: Input, view: screen.View, pointer_pixel: math.Vec2f) void {
    std.debug.assert(self.frame.source == null); // `begin` again before `end`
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
        .hovered_root = self.findRootAt(pointer),
    };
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
    if (self.frame.tooltip) self.writeTooltip();
    if (self.frame.open.constSlice()[0].node != null) self.drawLayout();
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
    const scope = self.top().scope;
    const paint: Paint = if (element.background) |background| .{ .background = background } else .none;
    self.openNode(element.layout, if (element.id) |name| makeId(scope, name) else null, paint, element.takes_pointer, .element);
}

/// Closes the box `open` opened.
pub fn close(self: *Ui) void {
    std.debug.assert(self.top().kind == .element); // `open` first, and every row or grid in it ended
    self.closeNode();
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
    self.openNode(.{
        .width = if (options.width) |width| .{ .fixed = width } else .{ .fit = .{} },
        .padding = .all(self.style.padding),
        .gap = self.style.spacing,
        .direction = .top_to_bottom,
        .floating = .{ .to = .canvas, .anchor = options.anchor, .target_anchor = options.anchor, .offset = .{ .x = options.offset.x, .y = -options.offset.y } },
    }, makeId(none, title), .{ .background = .{ .color = self.style.window_color, .panel = self.style.window_panel } }, true, .window);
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

pub fn endGrid(self: *Ui) void {
    if (self.top().kind == .grid_row) self.closeNode();
    std.debug.assert(self.top().kind == .grid); // `grid` first
    self.closeNode();
}

/// Writes text formatted as `std.fmt` does, of any length, wrapped at its words to the width it is
/// given; `\n` starts a line.
pub fn text(self: *Ui, comptime format: []const u8, args: anytype) void {
    self.scratch.clearRetainingCapacity();
    // Out of memory goes without the text for this step.
    self.scratch.print(self.allocator, format, args) catch return;
    self.addTextNode(self.scratch.items, self.style.text_color, .words);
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

/// An item slot, `Style.slot_size` square, holding `item` or empty: whether it was clicked this
/// step. Slots are known by `index` within their window, so an inventory's are its indices.
pub fn slot(self: *Ui, index: u32, item: ?SlotItem, options: SlotOptions) bool {
    self.enterGridCell();
    const id = makeIndexId(self.top().scope, slot_tag, index);
    const state = self.interact(id, options.enabled);
    const side = self.style.slot_size;
    const color = if (options.selected) self.style.slot_selected_color else pickColor(self.style.slot_colors, state, options.enabled);
    self.openNode(.{
        .width = .{ .fixed = side },
        .height = .{ .fixed = side },
        .alignment = .{ .x = .center, .y = .center },
    }, id, .{ .background = .{ .color = color, .panel = self.style.slot_panel } }, true, .widget);
    defer self.closeNode();
    const held = item orelse return state.clicked;
    const sprite = held.atlas.sprite(held.sprite) orelse return state.clicked;
    // The sprite fits inside the slot's padding, keeping its shape.
    const inset = self.style.spacing;
    const room = @max(side - 2 * inset, 0);
    const natural = spriteSize(sprite);
    const fit = if (natural.x > 0 and natural.y > 0) @min(room / natural.x, room / natural.y) else 0;
    self.openNode(.{ .width = .{ .fixed = natural.x * fit }, .height = .{ .fixed = natural.y * fit } }, null, .{ .sprite = .{ .atlas = held.atlas, .sprite = sprite, .tint = .white } }, true, .widget);
    self.closeNode();
    if (held.count > 1) {
        self.scratch.clearRetainingCapacity();
        self.scratch.print(self.allocator, "{d}", .{held.count}) catch return state.clicked;
        self.openNode(.{ .floating = .{ .anchor = .bottom_right, .target_anchor = .bottom_right, .offset = .{ .x = -inset, .y = -inset } } }, null, .none, false, .widget);
        self.addTextNode(self.scratch.items, self.style.text_color, .newlines);
        self.closeNode();
    }
    return state.clicked;
}

/// Text shown by the pointer while it is over the widget declared last, formatted as `text`'s, drawn
/// over everything. The last one asked for in a step is shown.
pub fn tooltip(self: *Ui, comptime format: []const u8, args: anytype) void {
    if (!self.isHoveredId(self.frame.last)) return;
    self.tooltip_text.clearRetainingCapacity();
    self.tooltip_text.print(self.allocator, format, args) catch return;
    self.frame.tooltip = true;
}

/// Tags a slot's id apart from a box known by its place, whose index it might share.
const slot_tag: u8 = 0;
const place_tag: u8 = 1;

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
}

/// A text in the box open, laid out in the style's font and size.
fn addTextNode(self: *Ui, string: []const u8, color: math.Color, wrap: Layout.Text.Wrap) void {
    if (!std.unicode.utf8ValidateSlice(string)) return self.warnInvalidText();
    self.enterGridCell();
    const parent = self.topMut();
    const id = makeIndexId(parent.id, place_tag, parent.children);
    parent.children += 1;
    self.frame.last = id;
    if (parent.node == null) return;
    self.decls.ensureUnusedCapacity(self.allocator, 1) catch return;
    _ = self.layout.addText(.{ .string = string, .font = self.style.font, .size = self.style.text_size, .wrap = wrap }) catch return;
    self.decls.appendAssumeCapacity(.{ .id = id, .root = parent.root, .paint = .{ .text = color } });
}

/// Inside a grid, the next cell: a new row of it opened when the last is full.
fn enterGridCell(self: *Ui) void {
    const opened = self.frame.open.slice();
    const in_row = opened[opened.len - 1].kind == .grid_row;
    const holder = &opened[if (in_row) opened.len - 2 else opened.len - 1];
    const cells = &(holder.grid orelse return);
    if (cells.count % cells.columns == 0) {
        if (in_row) self.closeNode();
        self.openNode(.{ .gap = self.style.spacing }, null, .none, true, .grid_row);
    }
    cells.count += 1;
}

/// The step's layout solved and drawn, root by root, and where each box went remembered for the next.
fn drawLayout(self: *Ui) void {
    // Out of memory goes without drawing the step; the last step's places stand.
    self.layout.solve() catch return;
    self.boxes.clearRetainingCapacity();
    self.takers.clearRetainingCapacity();
    for (self.layout.roots.items) |root| {
        var index: ?u32 = root;
        while (index) |at| : (index = self.layout.nextInRoot(root, at)) {
            const rect = self.layout.nodes.items[at].rect();
            const decl = self.decls.items[at];
            self.boxes.put(self.allocator, decl.id, .{ .rect = rect, .root = decl.root }) catch {};
            switch (decl.paint) {
                .none => {},
                .background => |background| {
                    self.writePanel(background.panel, rect, background.color);
                    if (decl.root != none) self.takers.append(self.allocator, .{ .rect = rect, .root = decl.root }) catch {};
                },
                .sprite => |art| self.writeSprite(art.atlas, art.sprite, rect, art.tint),
                .text => |color| self.writeLines(at, color),
            }
        }
    }
}

/// The root of the topmost box that took the pointer at `pointer` last step, or `none`.
fn findRootAt(self: *const Ui, pointer: math.Vec2f) Id {
    var index = self.takers.items.len;
    while (index > 0) {
        index -= 1;
        const taker = self.takers.items[index];
        if (taker.rect.contains(pointer)) return taker.root;
    }
    return none;
}

/// Whether the box `id` is under the pointer, where it was last step, with nothing that takes the
/// pointer over it.
fn isHoveredId(self: *const Ui, id: Id) bool {
    if (self.frame.hovered_root == none) return false;
    const known = self.boxes.get(id) orelse return false;
    return known.root == self.frame.hovered_root and known.rect.contains(self.frame.pointer);
}

const Interaction = struct {
    hovered: bool = false,
    held: bool = false,
    clicked: bool = false,
};

/// How the pointer meets the widget `id`: a press on it makes it active until the button is up, and
/// it is clicked when that release is on it too.
fn interact(self: *Ui, id: Id, enabled: bool) Interaction {
    const hovered = self.isHoveredId(id) and (self.active == none or self.active == id);
    if (!enabled) return .{ .hovered = hovered };
    if (hovered and self.frame.pointer_pressed) self.active = id;
    const mine = self.active == id;
    return .{ .hovered = hovered, .held = mine and self.frame.pointer_down, .clicked = mine and hovered and !self.frame.pointer_down };
}

fn pickColor(states: Style.States, state: Interaction, enabled: bool) math.Color {
    if (!enabled) return states.disabled;
    if (state.held) return states.pressed;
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
    for (&self.captured, 0..) |*captured, button_index| {
        if (!captured.*) continue;
        self.filtered.buttons_down[button_index] = false;
        self.filtered.buttons_pressed[button_index] = false;
        self.filtered.buttons_released[button_index] = false;
        if (!source.buttons_down[button_index]) captured.* = false;
    }
}

/// The tooltip's box by the pointer, kept on the canvas, over everything.
fn writeTooltip(self: *Ui) void {
    const padding = self.style.button_padding;
    const offset = self.style.tooltip_offset;
    self.openNode(.{
        .padding = .symmetric(padding.x, padding.y),
        .floating = .{
            .to = .{ .point = .{ .x = self.frame.pointer.x + offset.x, .y = self.frame.pointer.y + offset.y } },
            .z = std.math.maxInt(i16),
            .stay_on_canvas = true,
        },
    }, null, .{ .background = .{ .color = self.style.window_color, .panel = self.style.window_panel } }, false, .element);
    self.addTextNode(self.tooltip_text.items, self.style.text_color, .newlines);
    self.closeNode();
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

    /// A step begun on `view` as on a Mac, where a cursor's coordinates are points: its pixel is the
    /// cursor times the content scale.
    fn begin(ui: *Ui, polled: Input, on: screen.View) void {
        const cursor = polled.cursorPosition();
        ui.beginAt(polled, on, .{ .x = cursor.x * on.content_scale, .y = cursor.y * on.content_scale });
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
            ui.beginAt(state.input(), view, .{ .x = cursor.x * pixels_per_coordinate, .y = cursor.y * pixels_per_coordinate });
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

test "out of memory at any allocation goes without, never fails or leaks" {
    var state: InputState = .{};
    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = fail_index });
        var ui: Ui = .init(failing.allocator(), testing.style());
        defer ui.deinit();
        for (0..2) |_| {
            _ = testing.stepButton(&ui, &state, true);
            testing.begin(&ui, state.input(), testing.view);
            ui.window("##more", .{ .width = 30 });
            ui.grid(2);
            for (0..3) |index| _ = ui.slot(@intCast(index), null, .{});
            ui.endGrid();
            ui.text("A{d} AA AA", .{12});
            ui.endWindow();
            ui.end();
        }
        if (!failing.has_induced_failure) break;
    }
}
