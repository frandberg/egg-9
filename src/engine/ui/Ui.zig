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
//! **The UI takes input first.** A press on a window is the UI's: `input()` is the step's input with
//! the presses and the wheel the UI took held back, and a button pressed on the UI held back until it
//! comes up, its release included — so a click on a panel is not an attack, whatever the game reads
//! from that input, its `Input.Actions` among it. Keys always pass: no widget reads them.
//!
//! **Points, y down.** What a window holds is laid out down a column from its top-left, in points
//! from the canvas's top-left — its pixels over the display's content scale, so a UI reads the same
//! size on any display; the pointer is found in the same points. A window's `offset` is the screen
//! layer's (points from its anchor, y up). Widgets are known by their window's title and their
//! label: text after `##` in either is not shown, so buttons "Use##1" and "Use##2" both read "Use".
//!
//! **A window is sized by what it held the step before**, as immediate-mode UIs are: on the step it
//! first appears it is laid out and measured but not drawn, and it follows its content's size a step
//! late after that.
//!
//! **A label is kept at a point of the world** (`label`): a name or a health bar over a head, laid out
//! as a window's contents are, with no panel, drawn on the step it is declared and taking no input.
//!
//! Not supported yet: text fields and keyboard focus, scrolling and clipping, text wrapped to a width,
//! and dragging items between slots.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const utils = @import("utils");

const Renderer2D = @import("../renderer2d/Renderer2D.zig");
const screen = @import("../renderer2d/screen/screen.zig");
const sprites = @import("../renderer2d/sprite/sprites.zig");
const text_layout = @import("../renderer2d/text/layout.zig");
const text_quads = @import("../renderer2d/text/quads.zig");
const Style = @import("Style.zig");
const Camera = @import("../camera/Camera.zig").Camera;

const Input = core.Input;
const InputState = core.InputState;

const log = std.log.scoped(.engine);

const Ui = @This();

const button_count = std.meta.fieldNames(Input.MouseButton).len;
/// How deep rows and grids nest in a window, its own column included.
const max_depth = 8;

/// A widget's or a window's identity: its label hashed with its window's. `none` is no widget.
const Id = u64;
const none: Id = 0;

allocator: std.mem.Allocator,
/// How it looks. May be changed between steps.
style: Style,
/// What the last step draws, in the screen layer's pixels, in the order drawn.
quads: std.ArrayList(Renderer2D.Quad) = .empty,
/// Where a text is formatted before it is laid out.
scratch: std.ArrayList(u8) = .empty,
/// The step's tooltip, formatted.
tooltip_text: std.ArrayList(u8) = .empty,
/// Each window drawn in the last step, by id: its size and where it was.
windows: std.AutoArrayHashMapUnmanaged(Id, Remembered) = .empty,
/// The widget a press began on, until the button comes up.
active: Id = none,
/// Buttons pressed on the UI and not yet up: held back from `input()` until they are.
captured: [button_count]bool = @splat(false),
/// The last step's input with what the UI took held back.
filtered: InputState = .{},
/// Counts steps, so a window not drawn in the last one is forgotten.
step: u64 = 0,
/// Each fallback taken, logged once.
warned: struct { invalid_text: bool = false, panel_sprite: bool = false } = .{},
frame: Frame = .{},

const Remembered = struct {
    /// Its whole size, measured when it last ended.
    size: math.Vec2f,
    /// Where it was — what the pointer is tested against.
    rect: math.AABB2f,
    /// Its place in its step's drawing order: a later window is over an earlier one.
    order: u32,
    /// The step it was last in.
    seen: u64,
};

/// What one step knows, from `begin` to `end`.
const Frame = struct {
    source: ?*const InputState = null,
    view: screen.View = .{ .size = .{ .width = 0, .height = 0 } },
    pointer: math.Vec2f = .{ .x = 0, .y = 0 },
    pointer_down: bool = false,
    pointer_pressed: bool = false,
    /// The topmost window under the pointer, where the windows were last step.
    hovered_window: Id = none,
    /// Whether the pointer is over a window drawn this step.
    over_window: bool = false,
    window: ?Window = null,
    containers: utils.BoundedArray(Container, max_depth) = .{},
    windows_ended: u32 = 0,
    /// Whether the last widget is under the pointer — what `tooltip` asks.
    last_hovered: bool = false,
    tooltip: bool = false,
};

/// A window, or a label at a point of the world (`label`), which is laid out as a window is but takes
/// no input.
const Window = struct {
    id: Id,
    options: WindowOptions,
    rect: math.AABB2f,
    /// False on the step a window first appears: laid out and measured, neither drawn nor pressed.
    drawing: bool,
    label: ?Label = null,

    /// A label's: where its quads start in the step's, and the point it is laid out from and moved to
    /// its anchor once its size is known.
    const Label = struct {
        first_quad: usize,
        at: math.Vec2f,
    };
};

/// Where the next widget goes: down a column, or along a line that wraps after `columns` in a grid.
const Container = struct {
    kind: Kind,
    /// Its top-left.
    origin: math.Vec2f,
    /// The width a widget asked to fill takes, where it is known.
    fill_width: ?f32 = null,
    /// The size of what it holds so far, from its origin.
    extent: math.Vec2f = .{ .x = 0, .y = 0 },
    /// A line's: the right edge of its last widget, and the top of its current line.
    cursor: math.Vec2f = .{ .x = 0, .y = 0 },
    count: u32 = 0,

    const Kind = union(enum) {
        column,
        /// Side by side; in a grid, wrapping after this many.
        line: ?u32,
    };

    /// Where the next widget's top-left goes, from the origin.
    fn next(self: Container, spacing: f32) math.Vec2f {
        if (self.count == 0) return .{ .x = 0, .y = 0 };
        const below: math.Vec2f = .{ .x = 0, .y = self.extent.y + spacing };
        return switch (self.kind) {
            .column => below,
            .line => |columns| if (columns != null and self.count % columns.? == 0) below else .{ .x = self.cursor.x + spacing, .y = self.cursor.y },
        };
    }

    /// A widget of `size` put at `at`.
    fn advance(self: *Container, at: math.Vec2f, size: math.Vec2f) void {
        self.cursor = .{ .x = at.x + size.x, .y = at.y };
        self.extent = .{ .x = @max(self.extent.x, at.x + size.x), .y = @max(self.extent.y, at.y + size.y) };
        self.count += 1;
    }
};

/// Where a window is.
pub const WindowOptions = struct {
    /// The point of the canvas the window keeps to, and the window's own corner, edge or center put
    /// there: a window anchored `.right` has the middle of its right edge at the canvas's.
    anchor: screen.Anchor = .center,
    /// Points from the anchor, y up, as the screen layer's are: 16 in from the right edge is
    /// `.{ .x = -16, .y = 0 }`.
    offset: math.Vec2f = .{ .x = 0, .y = 0 },
    /// Its width in points; `null` fits what it holds.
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
    /// Its width in points; `null` fills a fixed-width window, else `Style.bar_width`.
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
    return .{ .allocator = allocator, .style = style };
}

pub fn deinit(self: *Ui) void {
    self.quads.deinit(self.allocator);
    self.scratch.deinit(self.allocator);
    self.tooltip_text.deinit(self.allocator);
    self.windows.deinit(self.allocator);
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
    self.step += 1;
    self.quads.clearRetainingCapacity();
    // A pixel into points by the content scale, as widgets are sized — not the cursor's own
    // coordinates, which are pixels already where the scale is not their ratio (`src/core/CLAUDE.md`).
    const pointer: math.Vec2f = .{ .x = pointer_pixel.x / view.content_scale, .y = pointer_pixel.y / view.content_scale };
    self.frame = .{
        .source = polled.state,
        .view = view,
        .pointer = pointer,
        .pointer_down = polled.isMouseButtonDown(.left),
        .pointer_pressed = polled.wasMouseButtonPressed(.left),
        .hovered_window = self.findWindowAt(pointer),
    };
}

/// Ends a step: what the UI took is held back from `input()`, and what it drew is ready for `draw`.
pub fn end(self: *Ui) void {
    std.debug.assert(self.frame.source != null and self.frame.window == null); // `endWindow` first
    if (self.frame.tooltip) self.writeTooltip();
    self.filterInput();
    if (!self.frame.pointer_down) self.active = none;
    var index: usize = 0;
    while (index < self.windows.count()) {
        if (self.windows.values()[index].seen != self.step) self.windows.swapRemoveAt(index) else index += 1;
    }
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

/// Opens a window titled `title`, its title written as its first line; what follows until
/// `endWindow` is inside it. A later window is drawn over an earlier one and takes the pointer
/// first.
pub fn window(self: *Ui, title: []const u8, options: WindowOptions) void {
    std.debug.assert(self.frame.source != null and self.frame.window == null); // inside `begin`, not nested
    const id = makeId(none, title);
    const remembered = self.windows.get(id);
    var size: math.Vec2f = if (remembered) |known| known.size else .{ .x = 0, .y = 0 };
    if (options.width) |width| size.x = width;
    const rect = self.placeWindow(size, options);
    self.frame.window = .{ .id = id, .options = options, .rect = rect, .drawing = remembered != null };
    if (remembered != null) self.writePanel(self.style.window_panel, rect, self.style.window_color);
    const padding = self.style.padding;
    self.frame.containers.clear();
    self.frame.containers.append(.{
        .kind = .column,
        .origin = .{ .x = rect.min.x + padding, .y = rect.min.y + padding },
        .fill_width = if (options.width) |width| @max(width - 2 * padding, 0) else null,
    }) catch unreachable; // Emptied above.
    const shown = visibleLabel(title);
    if (shown.len > 0) self.writeTextWidget(shown, self.style.title_color);
}

/// Opens a label at `point` of the world, as `camera` shows it on the canvas: what follows until
/// `endLabel` — a name, a health bar — is laid out as in a window, with no panel, kept at the point
/// as the camera moves. It takes no input: the pointer passes through it to the game, and a button
/// in it is never clicked. Drawn in the order it is declared: labels before windows stay under them.
pub fn label(self: *Ui, camera: Camera, point: math.Vec2f, options: LabelOptions) void {
    std.debug.assert(self.frame.source != null and self.frame.window == null); // inside `begin`, not nested
    const scale = self.frame.view.content_scale;
    const pixel = camera.worldToPixel(point, self.frame.view.size);
    const at: math.Vec2f = .{ .x = pixel.x / scale + options.offset.x, .y = pixel.y / scale - options.offset.y };
    self.frame.window = .{
        .id = none,
        .options = .{ .anchor = options.anchor },
        .rect = .{ .min = at, .max = at },
        .drawing = true,
        .label = .{ .first_quad = self.quads.items.len, .at = at },
    };
    self.frame.containers.clear();
    self.frame.containers.append(.{ .kind = .column, .origin = at }) catch unreachable; // Emptied above.
}

/// Closes the label `label` opened, moving what it drew to its anchor.
pub fn endLabel(self: *Ui) void {
    const current = self.frame.window orelse unreachable; // `label` first
    const opened = current.label orelse unreachable; // a window is ended by `endWindow`
    std.debug.assert(self.frame.containers.len == 1); // every row and grid ended
    const size = self.frame.containers.constSlice()[0].extent;
    const x: f32 = switch (current.options.anchor) {
        .bottom_left, .left, .top_left => 0,
        .bottom, .center, .top => -size.x / 2,
        .bottom_right, .right, .top_right => -size.x,
    };
    const y: f32 = switch (current.options.anchor) {
        .top_left, .top, .top_right => 0,
        .left, .center, .right => -size.y / 2,
        .bottom_left, .bottom, .bottom_right => -size.y,
    };
    // Points y down into the screen layer's pixels, y up.
    const scale = self.frame.view.content_scale;
    for (self.quads.items[opened.first_quad..]) |*quad| {
        quad.transform.position.x += x * scale;
        quad.transform.position.y -= y * scale;
    }
    self.frame.window = null;
    self.frame.containers.clear();
}

/// Closes the window `window` opened.
pub fn endWindow(self: *Ui) void {
    const current = self.frame.window orelse unreachable; // `window` first
    std.debug.assert(current.label == null); // a label is ended by `endLabel`
    std.debug.assert(self.frame.containers.len == 1); // every row and grid ended
    const content = self.frame.containers.constSlice()[0].extent;
    const padding = self.style.padding;
    const size: math.Vec2f = .{ .x = current.options.width orelse content.x + 2 * padding, .y = content.y + 2 * padding };
    const rect = self.placeWindow(size, current.options);
    if (current.drawing and current.rect.contains(self.frame.pointer)) self.frame.over_window = true;
    // Out of memory forgets it: it is measured again next step, not drawn.
    self.windows.put(self.allocator, current.id, .{ .size = size, .rect = rect, .order = self.frame.windows_ended, .seen = self.step }) catch {};
    self.frame.windows_ended += 1;
    self.frame.window = null;
    self.frame.containers.clear();
}

/// What follows until `endRow` is side by side.
pub fn row(self: *Ui) void {
    self.openContainer(null);
}

pub fn endRow(self: *Ui) void {
    self.closeContainer();
}

/// What follows until `endGrid` is side by side, wrapping after `columns` — an inventory's slots.
pub fn grid(self: *Ui, columns: u32) void {
    std.debug.assert(columns > 0);
    self.openContainer(columns);
}

pub fn endGrid(self: *Ui) void {
    self.closeContainer();
}

/// Writes text formatted as `std.fmt` does, of any length; `\n` starts a line.
pub fn text(self: *Ui, comptime format: []const u8, args: anytype) void {
    self.scratch.clearRetainingCapacity();
    // Out of memory goes without the text for this step.
    self.scratch.print(self.allocator, format, args) catch return;
    self.writeTextWidget(self.scratch.items, self.style.text_color);
}

/// A button reading `caption`: whether it was clicked this step — pressed on it and released on it.
pub fn button(self: *Ui, caption: []const u8, options: ButtonOptions) bool {
    const window_id = self.currentWindow().id;
    const shown = visibleLabel(caption);
    const measured = self.measureText(shown);
    const padding = self.style.button_padding;
    const rect = self.place(.{ .x = options.width orelse measured.max_x + 2 * padding.x, .y = measured.height + 2 * padding.y });
    const state = self.interact(makeId(window_id, caption), rect, options.enabled);
    if (!self.currentWindow().drawing) return false;
    self.writePanel(self.style.button_panel, rect, pickColor(self.style.button_colors, state, options.enabled));
    const center_x = (rect.min.x + rect.max.x) / 2;
    self.writeText(shown, .{ .x = center_x - (measured.min_x + measured.max_x) / 2, .y = rect.min.y + padding.y }, if (options.enabled) self.style.text_color else self.style.disabled_text_color);
    return state.clicked;
}

/// A bar filled `fraction` of its width, from the left: health, progress. Clamped to `0..1`.
pub fn progressBar(self: *Ui, fraction: f32, options: BarOptions) void {
    const fill_width = self.frame.containers.constSlice()[self.frame.containers.len - 1].fill_width;
    const rect = self.place(.{ .x = options.width orelse fill_width orelse self.style.bar_width, .y = self.style.bar_height });
    self.frame.last_hovered = self.isHovered(rect);
    if (!self.currentWindow().drawing) return;
    self.writeRect(rect, self.style.bar_track_color);
    // `!(fraction > 0)` is true of NaN too: a bar of no number draws empty.
    const filled = if (!(fraction > 0)) 0 else @min(fraction, 1);
    if (filled > 0) self.writeRect(.{ .min = rect.min, .max = .{ .x = rect.min.x + (rect.max.x - rect.min.x) * filled, .y = rect.max.y } }, options.color orelse self.style.bar_fill_color);
}

/// The sprite at `index` of `atlas`, a loaded atlas the game keeps loaded. An index the atlas lacks
/// draws nothing, in the size asked or none.
pub fn icon(self: *Ui, atlas: core.Assets.Atlas, index: u32, options: IconOptions) void {
    const found = atlas.sprite(index);
    const size = options.size orelse if (found) |sprite| spriteSize(sprite) else math.Vec2f{ .x = 0, .y = 0 };
    const rect = self.place(size);
    self.frame.last_hovered = self.isHovered(rect);
    if (!self.currentWindow().drawing) return;
    if (found) |sprite| self.writeSprite(atlas, sprite, rect, options.tint);
}

/// An item slot, `Style.slot_size` square, holding `item` or empty: whether it was clicked this
/// step. Slots are known by `index` within their window, so an inventory's are its indices.
pub fn slot(self: *Ui, index: u32, item: ?SlotItem, options: SlotOptions) bool {
    const window_id = self.currentWindow().id;
    const side = self.style.slot_size;
    const rect = self.place(.{ .x = side, .y = side });
    const state = self.interact(makeIndexId(window_id, index), rect, options.enabled);
    if (!self.currentWindow().drawing) return false;
    const color = if (options.selected) self.style.slot_selected_color else pickColor(self.style.slot_colors, state, options.enabled);
    self.writePanel(self.style.slot_panel, rect, color);
    const held = item orelse return state.clicked;
    const sprite = held.atlas.sprite(held.sprite) orelse return state.clicked;
    // The sprite fits inside the slot's padding, keeping its shape.
    const inset = self.style.spacing;
    const room = @max(side - 2 * inset, 0);
    const natural = spriteSize(sprite);
    const fit = if (natural.x > 0 and natural.y > 0) @min(room / natural.x, room / natural.y) else 0;
    const center: math.Vec2f = .{ .x = (rect.min.x + rect.max.x) / 2, .y = (rect.min.y + rect.max.y) / 2 };
    const half: math.Vec2f = .{ .x = natural.x * fit / 2, .y = natural.y * fit / 2 };
    self.writeSprite(held.atlas, sprite, .{ .min = .{ .x = center.x - half.x, .y = center.y - half.y }, .max = .{ .x = center.x + half.x, .y = center.y + half.y } }, .white);
    if (held.count > 1) {
        self.scratch.clearRetainingCapacity();
        self.scratch.print(self.allocator, "{d}", .{held.count}) catch return state.clicked;
        const measured = self.measureText(self.scratch.items);
        self.writeText(self.scratch.items, .{ .x = rect.max.x - inset - measured.max_x, .y = rect.max.y - inset - measured.height }, self.style.text_color);
    }
    return state.clicked;
}

/// Text shown by the pointer while it is over the last widget, formatted as `text`'s, drawn over
/// everything at `end`. The last one asked for in a step is shown.
pub fn tooltip(self: *Ui, comptime format: []const u8, args: anytype) void {
    if (!self.frame.last_hovered) return;
    self.tooltip_text.clearRetainingCapacity();
    self.tooltip_text.print(self.allocator, format, args) catch return;
    self.frame.tooltip = true;
}

fn currentWindow(self: *const Ui) Window {
    return self.frame.window orelse unreachable; // a widget outside a window
}

/// The topmost window under `pointer`, as the windows were placed last step.
fn findWindowAt(self: *const Ui, pointer: math.Vec2f) Id {
    var found: Id = none;
    var order: u32 = 0;
    for (self.windows.keys(), self.windows.values()) |id, known| {
        if (!known.rect.contains(pointer)) continue;
        if (found == none or known.order > order) {
            found = id;
            order = known.order;
        }
    }
    return found;
}

/// Where a window of `size` is for `options`, in points from the canvas's top-left.
fn placeWindow(self: *const Ui, size: math.Vec2f, options: WindowOptions) math.AABB2f {
    const scale = self.frame.view.content_scale;
    const height: f32 = @floatFromInt(self.frame.view.size.height);
    const at = screen.locate(self.frame.view.size, options.anchor, .{ .x = options.offset.x * scale, .y = options.offset.y * scale });
    const anchor: math.Vec2f = .{ .x = at.x / scale, .y = (height - at.y) / scale };
    const x = switch (options.anchor) {
        .bottom_left, .left, .top_left => anchor.x,
        .bottom, .center, .top => anchor.x - size.x / 2,
        .bottom_right, .right, .top_right => anchor.x - size.x,
    };
    const y = switch (options.anchor) {
        .top_left, .top, .top_right => anchor.y,
        .left, .center, .right => anchor.y - size.y / 2,
        .bottom_left, .bottom, .bottom_right => anchor.y - size.y,
    };
    return .{ .min = .{ .x = x, .y = y }, .max = .{ .x = x + size.x, .y = y + size.y } };
}

/// A widget of `size` laid out in the current container: where it is.
fn place(self: *Ui, size: math.Vec2f) math.AABB2f {
    _ = self.currentWindow();
    const top = &self.frame.containers.slice()[self.frame.containers.len - 1];
    const at = top.next(self.style.spacing);
    top.advance(at, size);
    const min: math.Vec2f = .{ .x = top.origin.x + at.x, .y = top.origin.y + at.y };
    return .{ .min = min, .max = .{ .x = min.x + size.x, .y = min.y + size.y } };
}

fn openContainer(self: *Ui, columns: ?u32) void {
    _ = self.currentWindow();
    const parent = self.frame.containers.constSlice()[self.frame.containers.len - 1];
    const at = parent.next(self.style.spacing);
    self.frame.containers.append(.{ .kind = .{ .line = columns }, .origin = .{ .x = parent.origin.x + at.x, .y = parent.origin.y + at.y } }) catch
        unreachable; // rows and grids nested deeper than `max_depth`
}

/// Ends the innermost row or grid, laid out in its parent as one widget of the size it holds.
fn closeContainer(self: *Ui) void {
    std.debug.assert(self.frame.containers.len > 1); // a row or a grid to end
    const child = self.frame.containers.pop() orelse unreachable;
    std.debug.assert(child.kind == .line);
    _ = self.place(child.extent);
}

/// Whether `rect`, in the current window, is under the pointer — not under a window over it, nor while
/// a press that began on another widget is held.
fn isHovered(self: *const Ui, rect: math.AABB2f) bool {
    const current = self.currentWindow();
    return current.label == null and current.drawing and current.id == self.frame.hovered_window and rect.contains(self.frame.pointer);
}

const Interaction = struct {
    hovered: bool = false,
    held: bool = false,
    clicked: bool = false,
};

/// How the pointer meets the widget `id` at `rect`: a press on it makes it active until the button is
/// up, and it is clicked when that release is on it too.
fn interact(self: *Ui, id: Id, rect: math.AABB2f, enabled: bool) Interaction {
    const hovered = self.isHovered(rect) and (self.active == none or self.active == id);
    self.frame.last_hovered = hovered;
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

/// The step's input, less what the UI took: when the pointer is over a window or a press on the UI is
/// held, the presses and the wheel; and a button pressed on the UI until it is up, its release with it.
fn filterInput(self: *Ui) void {
    const source = self.frame.source orelse unreachable;
    self.filtered = source.*;
    if (self.frame.over_window or self.active != none) {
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

/// A text measured in the style's font and size, in points from its top-left: its ink's left and
/// right, and its lines' height.
const Measured = struct {
    min_x: f32 = 0,
    max_x: f32 = 0,
    height: f32 = 0,
};

fn measureText(self: *Ui, string: []const u8) Measured {
    const font = self.style.font;
    const size = self.style.text_size;
    const lines: f32 = @floatFromInt(1 + std.mem.count(u8, string, "\n"));
    const height = (font.layout.ascent - font.layout.descent + (lines - 1) * font.layout.line_height) * size;
    const bounds = text_layout.measureBounds(font, string, .left) catch {
        self.warnInvalidText();
        return .{ .height = height };
    };
    if (bounds.isEmpty()) return .{ .height = height };
    return .{ .min_x = bounds.min.x * size, .max_x = @max(bounds.max.x, 0) * size, .height = height };
}

/// A text laid out as a widget in the current container.
fn writeTextWidget(self: *Ui, string: []const u8, color: math.Color) void {
    const measured = self.measureText(string);
    const rect = self.place(.{ .x = measured.max_x, .y = measured.height });
    self.frame.last_hovered = self.isHovered(rect);
    if (self.currentWindow().drawing) self.writeText(string, rect.min, color);
}

/// `string`'s glyphs, its first line's top at `top_left`.
fn writeText(self: *Ui, string: []const u8, top_left: math.Vec2f, color: math.Color) void {
    const font = self.style.font;
    const scale = self.frame.view.content_scale;
    const height: f32 = @floatFromInt(self.frame.view.size.height);
    const baseline = top_left.y + font.layout.ascent * self.style.text_size;
    const placement: text_quads.Placement = .{
        .transform = .{ .position = .{ .x = top_left.x * scale, .y = height - baseline * scale, .z = 0 } },
        .size = self.style.text_size * scale,
        .color = color,
        .layer = .screen,
    };
    var laid = text_layout.Layout.init(font, string, .left) catch return self.warnInvalidText();
    while (laid.next()) |glyph| self.quads.append(self.allocator, text_quads.makeQuad(font, glyph, placement)) catch return;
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

/// The tooltip's box by the pointer, kept on the canvas, and its text.
fn writeTooltip(self: *Ui) void {
    const measured = self.measureText(self.tooltip_text.items);
    const padding = self.style.button_padding;
    const size: math.Vec2f = .{ .x = measured.max_x + 2 * padding.x, .y = measured.height + 2 * padding.y };
    const scale = self.frame.view.content_scale;
    const canvas: math.Vec2f = .{ .x = @as(f32, @floatFromInt(self.frame.view.size.width)) / scale, .y = @as(f32, @floatFromInt(self.frame.view.size.height)) / scale };
    const offset = self.style.tooltip_offset;
    const x = @max(@min(self.frame.pointer.x + offset.x, canvas.x - size.x), 0);
    const y = @max(@min(self.frame.pointer.y + offset.y, canvas.y - size.y), 0);
    const rect: math.AABB2f = .{ .min = .{ .x = x, .y = y }, .max = .{ .x = x + size.x, .y = y + size.y } };
    self.writePanel(self.style.window_panel, rect, self.style.window_color);
    self.writeText(self.tooltip_text.items, .{ .x = x + padding.x, .y = y + padding.y }, self.style.text_color);
}

/// `name` without what follows `##`.
fn visibleLabel(name: []const u8) []const u8 {
    const end_index = std.mem.indexOf(u8, name, "##") orelse return name;
    return name[0..end_index];
}

fn makeId(seed: Id, name: []const u8) Id {
    const id = std.hash.Wyhash.hash(seed, name);
    return if (id == none) 1 else id;
}

fn makeIndexId(seed: Id, index: u32) Id {
    // A slot's bytes start with a zero, which no label's do, so a slot and a label never share an id.
    var bytes: [5]u8 = undefined;
    bytes[0] = 0;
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
};

// The testing font's "AA": its ink 1 em wide (two advances of 0.5, the last ink 0.5 wide), its line
// 1.2 em tall (ascent 0.9, descent -0.3). At 16 points to the em a button of it is 16 + 2 × 12 points
// wide and 19.2 + 2 × 6 tall, and its window, 12 points of padding around it, 64 by 55.2.

test "a window is measured on the step it appears, then drawn kept to its anchor" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};

    _ = testing.stepButton(&ui, &state, true);
    try std.testing.expectEqual(@as(usize, 0), ui.quads.items.len);

    state.beginFrame();
    _ = testing.stepButton(&ui, &state, true);
    // The window's rectangle, the button's, and the label's two glyphs.
    try std.testing.expectEqual(@as(usize, 4), ui.quads.items.len);
    // Its top-left 16 points in from the canvas's, 64 by 55.2: centered on (48, 43.6) from the top,
    // which is 600 - 43.6 pixels up from the bottom.
    const panel = ui.quads.items[0].transform;
    try std.testing.expectApproxEqAbs(@as(f32, 48), panel.position.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 556.4), panel.position.y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 64), panel.scale.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 55.2), panel.scale.y, 1e-4);
    // The button inside its padding: from (28, 28) to (68, 59.2).
    const button_rect = ui.quads.items[1].transform;
    try std.testing.expectApproxEqAbs(@as(f32, 48), button_rect.position.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 600 - 43.6), button_rect.position.y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 40), button_rect.scale.x, 1e-4);
}

test "a window is placed in pixels at the display's content scale, its offset in points" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    const view: screen.View = .{ .size = .{ .width = 800, .height = 600 }, .content_scale = 2 };
    for (0..2) |_| {
        state.beginFrame();
        testing.begin(&ui, state.input(), view);
        ui.window("##w", .{ .anchor = .bottom_right, .offset = .{ .x = -10, .y = 10 }, .width = 100 });
        ui.text("AA", .{});
        ui.endWindow();
        ui.end();
    }
    // 100 points wide and 19.2 + 24 tall, its bottom-right 10 points in from the canvas's (400 by 300
    // points): from (290, 246.8) to (390, 290) in points, doubled in pixels and y up.
    const panel = ui.quads.items[0].transform;
    try std.testing.expectApproxEqAbs(@as(f32, 680), panel.position.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 600 - 2 * (246.8 + 290.0) / 2.0), panel.position.y, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 200), panel.scale.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 86.4), panel.scale.y, 1e-3);
}

test "a button is clicked when it is pressed and released on it, not when released elsewhere" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    try std.testing.expect(!testing.stepButton(&ui, &state, true)); // measured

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

test "a window left out for a step is forgotten, and measured again when it comes back" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    _ = testing.stepButton(&ui, &state, true);
    _ = testing.stepButton(&ui, &state, true);
    try std.testing.expect(ui.quads.items.len > 0);
    testing.begin(&ui, state.input(), testing.view);
    ui.end();
    _ = testing.stepButton(&ui, &state, true);
    try std.testing.expectEqual(@as(usize, 0), ui.quads.items.len);
}

test "text is formatted at any length, past what a fixed buffer holds" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    const many: [300]u8 = @splat('A');
    for (0..2) |_| {
        testing.begin(&ui, state.input(), testing.view);
        ui.window("##w", .{});
        ui.text("{s}{d}", .{ &many, 7 });
        ui.endWindow();
        ui.end();
    }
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
    // The pointer pressing on the button of a second label, whose top-left is at world (100, 0).
    testing.moveTo(&state, 510, 310);
    testing.click(&state, .press);
    testing.begin(&ui, state.input(), testing.view);
    ui.label(camera, .{ .x = 0, .y = 0 }, .{ .anchor = .bottom, .offset = .{ .x = 0, .y = 8 } });
    ui.text("AA", .{});
    _ = ui.button("A", .{});
    ui.endLabel();
    ui.label(camera, .{ .x = 100, .y = 0 }, .{ .anchor = .top_left });
    const clicked = ui.button("A", .{});
    ui.endLabel();
    ui.end();
    // Drawn on its first step: "AA"'s two glyphs, the button's rectangle and its glyph; then the
    // second label's button and its glyph.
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

test "a column stacks down, a row goes right, and a grid wraps after its columns" {
    const spacing = 5;
    var column: Container = .{ .kind = .column, .origin = .{ .x = 0, .y = 0 } };
    column.advance(column.next(spacing), .{ .x = 30, .y = 10 });
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 15 }, column.next(spacing));
    column.advance(column.next(spacing), .{ .x = 50, .y = 10 });
    try std.testing.expectEqual(math.Vec2f{ .x = 50, .y = 25 }, column.extent);

    var line: Container = .{ .kind = .{ .line = null }, .origin = .{ .x = 0, .y = 0 } };
    line.advance(line.next(spacing), .{ .x = 30, .y = 10 });
    try std.testing.expectEqual(math.Vec2f{ .x = 35, .y = 0 }, line.next(spacing));
    line.advance(line.next(spacing), .{ .x = 20, .y = 40 });
    try std.testing.expectEqual(math.Vec2f{ .x = 55, .y = 40 }, line.extent);

    // Two columns: the third cell starts a line below the tallest of the first two.
    var cells: Container = .{ .kind = .{ .line = 2 }, .origin = .{ .x = 0, .y = 0 } };
    cells.advance(cells.next(spacing), .{ .x = 10, .y = 10 });
    cells.advance(cells.next(spacing), .{ .x = 10, .y = 12 });
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 17 }, cells.next(spacing));
    cells.advance(cells.next(spacing), .{ .x = 10, .y = 10 });
    try std.testing.expectEqual(math.Vec2f{ .x = 15, .y = 17 }, cells.next(spacing));
}

test "slots in a grid are clicked by their index, and a row of them is laid out side by side" {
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
    // A slot's sprite fits its 36-point room keeping its shape: 18 by 36, from a 16 by 32 sprite.
    const sprite_quad = ui.quads.items[2].transform;
    try std.testing.expectApproxEqAbs(@as(f32, 18), sprite_quad.scale.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 36), sprite_quad.scale.y, 1e-4);
}

test "a progress bar fills its fraction of a fixed-width window, from the left" {
    var ui: Ui = .init(std.testing.allocator, testing.style());
    defer ui.deinit();
    var state: InputState = .{};
    for (0..2) |_| {
        testing.begin(&ui, state.input(), testing.view);
        ui.window("##w", .{ .anchor = .top_left, .width = 124 });
        ui.progressBar(0.25, .{});
        ui.progressBar(std.math.nan(f32), .{});
        ui.endWindow();
        ui.end();
    }
    // The window, the first bar's track and fill, the second's track alone.
    try std.testing.expectEqual(@as(usize, 4), ui.quads.items.len);
    // 100 points of track inside 12 points of padding; a quarter filled, from x = 12 to 37.
    try std.testing.expectApproxEqAbs(@as(f32, 100), ui.quads.items[1].transform.scale.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 25), ui.quads.items[2].transform.scale.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 24.5), ui.quads.items[2].transform.position.x, 1e-4);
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
            ui.window("##more", .{});
            ui.text("A{d}", .{12});
            ui.endWindow();
            ui.end();
        }
        if (!failing.has_induced_failure) break;
    }
}
