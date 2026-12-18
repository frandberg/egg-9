//! A UI's layout, in Clay's model: each step a tree of boxes is declared — each sized to fit what it
//! holds, to grow into the room its parent has left, to a fixed size or to a share of its parent —
//! with padding, a gap between children, a direction and an alignment; then `solve` works out where
//! every box is. Text is a box of its own, wrapped at its words when its parent is narrower than it.
//! A floating box is outside its parent's flow, attached to its parent, the canvas or a point, and
//! drawn over what is beneath it.
//!
//! Geometry only: what a box draws, and whether it takes the pointer, is its user's (`Ui`). Points,
//! y down, from the canvas's top-left.
//!
//! ```zig
//! try layout.reset(canvas_size);
//! _ = try layout.open(.{ .direction = .left_to_right, .width = .{ .grow = .{} }, .padding = .all(8), .gap = 8 });
//! _ = try layout.addText(.{ .string = "Health", .font = font, .size = 16 });
//! _ = try layout.open(.{ .width = .{ .grow = .{} } }); // a spacer, pushing what follows right
//! layout.close();
//! _ = try layout.addText(.{ .string = "Day 3", .font = font, .size = 16 });
//! layout.close();
//! try layout.solve();
//! ```
//!
//! **Sizes are solved one axis at a time, x first.** A box's own size comes up from what it holds;
//! then each parent hands the room it has left to its children that grow, the smallest first so they
//! even out, or takes what it lacks from its children that can shrink, the largest first, down to
//! what each needs at least — a text its longest word. Texts are then wrapped to their widths, and
//! heights are solved the same way from the wrapped lines.
//!
//! **A box may clip what it holds** (`Box.clip`): along the axes it clips, what it holds may run past
//! its edges — it is never shrunk to fit, and the box itself may shrink to its padding — it is moved
//! back by the clip's offset, and its drawing is cut to the box (`Node.clip`). A scroll area is one,
//! its offset how far it is scrolled, clamped by its user to what it holds (`Node.content`).
//!
//! Not supported yet: a floating box attached to a box other than its parent.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const utils = @import("utils");

const screen = @import("../renderer2d/screen/screen.zig");
const text_layout = @import("../renderer2d/text/layout.zig");

const Layout = @This();

/// How deep boxes nest, the canvas's root included.
pub const max_depth = 32;

/// Sizes within which a box fitting or growing is held: `max` always, `min` while its parent has
/// the room — a parent too small shrinks it toward what it holds at least.
pub const Range = struct {
    min: f32 = 0,
    max: f32 = std.math.inf(f32),
};

/// How a box is sized along one axis, in points.
pub const Sizing = union(enum) {
    /// The size of what it holds and its padding, held to the range — shrunk below it, toward what
    /// it holds at least, when its parent lacks room.
    fit: Range,
    /// The room its parent has left, shared with its siblings that grow, held to the range; across
    /// its parent's direction, the parent's whole inside.
    grow: Range,
    fixed: f32,
    /// This share of its parent's inside, `0..1`, less the gaps along its parent's direction.
    percent: f32,
};

/// Between a box's edge and what it holds.
pub const Padding = struct {
    left: f32 = 0,
    right: f32 = 0,
    top: f32 = 0,
    bottom: f32 = 0,

    pub fn all(amount: f32) Padding {
        return .{ .left = amount, .right = amount, .top = amount, .bottom = amount };
    }

    pub fn symmetric(x: f32, y: f32) Padding {
        return .{ .left = x, .right = x, .top = y, .bottom = y };
    }
};

/// Which way a box lays out what it holds.
pub const Direction = enum { left_to_right, top_to_bottom };

/// Where what a box holds sits in its room to spare: along its direction all together, across it each
/// on its own.
pub const Alignment = struct {
    x: X = .left,
    y: Y = .top,

    pub const X = enum { left, center, right };
    pub const Y = enum { top, center, bottom };
};

/// A box: how it is sized and how it lays out what it holds.
pub const Box = struct {
    width: Sizing = .{ .fit = .{} },
    height: Sizing = .{ .fit = .{} },
    padding: Padding = .{},
    /// Between one child and the next, along `direction`; a negative gap overlaps them.
    gap: f32 = 0,
    direction: Direction = .left_to_right,
    alignment: Alignment = .{},
    /// Outside its parent's flow, placed against what it is attached to; `null` in the flow.
    floating: ?Floating = null,
    /// What it holds cut to its edges and moved by an offset — a scroll area; `null` cuts nothing.
    clip: ?Clip = null,
};

/// Which axes a box cuts what it holds along, and how far it moves it back along them.
pub const Clip = struct {
    x: bool = false,
    y: bool = false,
    /// Points what it holds is moved back along the axes it clips, left and up: how far it is
    /// scrolled. Its floating boxes stay where they are.
    offset: math.Vec2f = .{ .x = 0, .y = 0 },
};

/// Where a floating box is: its own `anchor` put at `target_anchor` of what it is attached to, moved
/// by `offset`. A floating box sized to grow or by a share grows into what it is attached to.
pub const Floating = struct {
    to: Target = .parent,
    /// The box's own corner, edge or center put at the target's.
    anchor: screen.Anchor = .top_left,
    target_anchor: screen.Anchor = .top_left,
    /// Points from there, y down.
    offset: math.Vec2f = .{ .x = 0, .y = 0 },
    /// Drawn over boxes of a lower z; among one z, in the order declared, after the canvas's own flow.
    z: i16 = 0,
    /// Moved back onto the canvas where it would leave it: a tooltip by the pointer.
    stay_on_canvas: bool = false,

    pub const Target = union(enum) {
        parent,
        canvas,
        /// A point of the canvas, in points: a label over something in the world.
        point: math.Vec2f,
    };
};

/// A text, laid out in its font: one or more lines, a line's height apart.
pub const Text = struct {
    /// UTF-8, copied: a caller's buffer may be reused at once.
    string: []const u8,
    font: core.Assets.Font,
    /// The em's height, in points.
    size: f32,
    wrap: Wrap = .words,
    /// Where each line sits in the text's box.
    alignment: text_layout.Alignment = .left,

    pub const Wrap = enum {
        /// At its spaces, where its box is narrower than its lines; never narrower than its longest
        /// word, which overflows a box narrower still.
        words,
        /// Only at `\n`.
        newlines,
    };
};

/// A box declared, and where `solve` put it.
pub const Node = struct {
    box: Box,
    text: ?TextNode = null,
    /// One past its last descendant: its subtree is `index..end`, in the order declared.
    end: u32,
    /// Its size, in points.
    size: math.Vec2f = .{ .x = 0, .y = 0 },
    /// The least it may shrink to.
    min: math.Vec2f = .{ .x = 0, .y = 0 },
    /// Its top-left, in points from the canvas's.
    position: math.Vec2f = .{ .x = 0, .y = 0 },
    /// What it holds in its flow and its padding, once placed: past its size where it clips and they
    /// run over. A scroll area's offset goes up to this less its size.
    content: math.Vec2f = .{ .x = 0, .y = 0 },
    /// What its drawing is cut to — every clipping box it is inside, in points — or `null` for none. A
    /// clip of no area hides it.
    clip: ?math.AABB2f = null,

    pub fn rect(self: Node) math.AABB2f {
        return .{ .min = self.position, .max = .{ .x = self.position.x + self.size.x, .y = self.position.y + self.size.y } };
    }
};

pub const TextNode = struct {
    /// Its bytes in `Layout.strings`.
    start: u32,
    len: u32,
    font: core.Assets.Font,
    size: f32,
    wrap: Text.Wrap,
    alignment: text_layout.Alignment,
    /// Its widest line unwrapped, and its longest word, in points.
    natural_width: f32,
    longest_word: f32,
    /// Its lines in `Layout.lines`, once solved.
    first_line: u32 = 0,
    line_count: u32 = 0,

    /// From a line's top to the next's, in points.
    pub fn lineHeight(self: TextNode) f32 {
        return self.font.layout.line_height * self.size;
    }

    /// From a line's top to its baseline, in points.
    pub fn ascent(self: TextNode) f32 {
        return self.font.layout.ascent * self.size;
    }

    fn measureHeight(self: TextNode, lines: u32) f32 {
        const extra: f32 = @floatFromInt(@max(lines, 1) - 1);
        return (self.font.layout.ascent - self.font.layout.descent + extra * self.font.layout.line_height) * self.size;
    }
};

/// One line of a wrapped text: its bytes in `Layout.strings`, and its width in points.
pub const Line = struct {
    start: u32,
    end: u32,
    width: f32,
};

allocator: std.mem.Allocator,
/// Every box of the step, parents before their children: the canvas's root first.
nodes: std.ArrayList(Node) = .empty,
/// The texts' bytes.
strings: std.ArrayList(u8) = .empty,
/// The texts' lines, once solved.
lines: std.ArrayList(Line) = .empty,
/// The boxes drawn on their own — the root, then each floating box — in the order they are drawn.
roots: std.ArrayList(u32) = .empty,
/// The boxes open, the root first.
stack: utils.BoundedArray(u32, max_depth) = .{},
canvas: math.Vec2f = .{ .x = 0, .y = 0 },

pub fn init(allocator: std.mem.Allocator) Layout {
    return .{ .allocator = allocator };
}

pub fn deinit(self: *Layout) void {
    self.nodes.deinit(self.allocator);
    self.strings.deinit(self.allocator);
    self.lines.deinit(self.allocator);
    self.roots.deinit(self.allocator);
}

/// Starts a step on a canvas of `canvas` points: everything declared before is gone, and the root —
/// the canvas, laying out down it — is open.
pub fn reset(self: *Layout, canvas: math.Vec2f) std.mem.Allocator.Error!void {
    self.nodes.clearRetainingCapacity();
    self.strings.clearRetainingCapacity();
    self.lines.clearRetainingCapacity();
    self.roots.clearRetainingCapacity();
    self.stack.clear();
    self.canvas = canvas;
    try self.nodes.append(self.allocator, .{
        .box = .{ .width = .{ .fixed = canvas.x }, .height = .{ .fixed = canvas.y }, .direction = .top_to_bottom },
        .end = 1,
    });
    self.stack.append(0) catch unreachable; // Emptied above.
}

/// Opens a box in the one open: what is declared until its `close` is inside it. Its index.
pub fn open(self: *Layout, box: Box) std.mem.Allocator.Error!u32 {
    std.debug.assert(self.stack.len > 0); // `reset` first
    const index: u32 = @intCast(self.nodes.items.len);
    try self.nodes.append(self.allocator, .{ .box = box, .end = index + 1 });
    self.stack.append(index) catch unreachable; // boxes nested deeper than `max_depth`
    return index;
}

/// Closes the box opened last.
pub fn close(self: *Layout) void {
    std.debug.assert(self.stack.len > 1); // a box opened, not the root
    const index = self.stack.pop() orelse unreachable;
    self.nodes.items[index].end = @intCast(self.nodes.items.len);
}

/// A text in the box open. Its string must be UTF-8. Its index.
pub fn addText(self: *Layout, text: Text) std.mem.Allocator.Error!u32 {
    std.debug.assert(self.stack.len > 0); // `reset` first
    try self.strings.ensureUnusedCapacity(self.allocator, text.string.len);
    try self.nodes.ensureUnusedCapacity(self.allocator, 1);
    const start: u32 = @intCast(self.strings.items.len);
    self.strings.appendSliceAssumeCapacity(text.string);
    var longest_word: f32 = 0;
    var words = std.mem.tokenizeAny(u8, text.string, " \n");
    while (words.next()) |word| longest_word = @max(longest_word, measure(text.font, word) * text.size);
    const index: u32 = @intCast(self.nodes.items.len);
    self.nodes.appendAssumeCapacity(.{
        .box = .{},
        .end = index + 1,
        .text = .{
            .start = start,
            .len = @intCast(text.string.len),
            .font = text.font,
            .size = text.size,
            .wrap = text.wrap,
            .alignment = text.alignment,
            .natural_width = measure(text.font, text.string) * text.size,
            .longest_word = longest_word,
        },
    });
    return index;
}

/// Works out where every box is, once everything is declared and closed but the root.
pub fn solve(self: *Layout) std.mem.Allocator.Error!void {
    std.debug.assert(self.stack.len == 1); // every box closed
    self.nodes.items[0].end = @intCast(self.nodes.items.len);
    self.fitSizes(.x);
    self.distribute(.x);
    try self.wrapTexts();
    self.fitSizes(.y);
    self.distribute(.y);
    self.place();
    try self.orderRoots();
}

/// The lines of the text at `index`, once solved.
pub fn textLines(self: *const Layout, index: u32) []const Line {
    const text = self.nodes.items[index].text orelse unreachable; // a text's index
    return self.lines.items[text.first_line..][0..text.line_count];
}

/// A line's bytes.
pub fn lineString(self: *const Layout, line: Line) []const u8 {
    return self.strings.items[line.start..line.end];
}

/// The next box of `root`'s subtree after `index` in the order it is drawn — its floating boxes left
/// out, since each is drawn as a root of its own — or `null` past its last. Starts from `root` itself.
pub fn nextInRoot(self: *const Layout, root: u32, index: u32) ?u32 {
    const end = self.nodes.items[root].end;
    var next = index + 1;
    while (next < end) {
        const node = self.nodes.items[next];
        if (node.box.floating == null) return next;
        next = node.end;
    }
    return null;
}

const Axis = enum { x, y };

fn get(vector: math.Vec2f, axis: Axis) f32 {
    return switch (axis) {
        .x => vector.x,
        .y => vector.y,
    };
}

fn set(vector: *math.Vec2f, axis: Axis, value: f32) void {
    switch (axis) {
        .x => vector.x = value,
        .y => vector.y = value,
    }
}

fn sizing(box: Box, axis: Axis) Sizing {
    return switch (axis) {
        .x => box.width,
        .y => box.height,
    };
}

fn isAlong(box: Box, axis: Axis) bool {
    return switch (box.direction) {
        .left_to_right => axis == .x,
        .top_to_bottom => axis == .y,
    };
}

fn padStart(box: Box, axis: Axis) f32 {
    return switch (axis) {
        .x => box.padding.left,
        .y => box.padding.top,
    };
}

fn padTotal(box: Box, axis: Axis) f32 {
    return switch (axis) {
        .x => box.padding.left + box.padding.right,
        .y => box.padding.top + box.padding.bottom,
    };
}

fn clamp(value: f32, range: Range) f32 {
    return @min(@max(value, range.min), range.max);
}

/// Where along an axis an anchor is, from the start of a box: 0, a half or 1, y down.
fn findAnchorFraction(anchor: screen.Anchor) math.Vec2f {
    const x: f32 = switch (anchor) {
        .bottom_left, .left, .top_left => 0,
        .bottom, .center, .top => 0.5,
        .bottom_right, .right, .top_right => 1,
    };
    const y: f32 = switch (anchor) {
        .top_left, .top, .top_right => 0,
        .left, .center, .right => 0.5,
        .bottom_left, .bottom, .bottom_right => 1,
    };
    return .{ .x = x, .y = y };
}

fn measure(font: core.Assets.Font, string: []const u8) f32 {
    return text_layout.measureWidth(font, string) catch unreachable; // `addText` takes UTF-8
}

/// The children of `parent` in its flow, its floating boxes left out.
const FlowChildren = struct {
    nodes: []Node,
    next_index: u32,
    end: u32,

    fn init(nodes: []Node, parent: u32) FlowChildren {
        return .{ .nodes = nodes, .next_index = parent + 1, .end = nodes[parent].end };
    }

    fn next(self: *FlowChildren) ?*Node {
        while (self.next_index < self.end) {
            const node = &self.nodes[self.next_index];
            self.next_index = node.end;
            if (node.box.floating == null) return node;
        }
        return null;
    }
};

/// Each box's size along `axis` from what it holds, children before their parents.
fn fitSizes(self: *Layout, axis: Axis) void {
    const nodes = self.nodes.items;
    var index = nodes.len;
    while (index > 0) {
        index -= 1;
        const node = &nodes[index];
        if (node.text) |text| {
            switch (axis) {
                .x => {
                    node.size.x = text.natural_width;
                    node.min.x = if (text.wrap == .words) text.longest_word else text.natural_width;
                },
                .y => {
                    node.size.y = text.measureHeight(text.line_count);
                    node.min.y = node.size.y;
                },
            }
            continue;
        }
        const along = isAlong(node.box, axis);
        var content: f32 = 0;
        var content_min: f32 = 0;
        var count: u32 = 0;
        var children: FlowChildren = .init(nodes, @intCast(index));
        while (children.next()) |child| {
            if (along) {
                content += get(child.size, axis);
                content_min += get(child.min, axis);
            } else {
                content = @max(content, get(child.size, axis));
                content_min = @max(content_min, get(child.min, axis));
            }
            count += 1;
        }
        if (along and count > 1) {
            const gaps = node.box.gap * @as(f32, @floatFromInt(count - 1));
            content += gaps;
            content_min += gaps;
        }
        content += padTotal(node.box, axis);
        content_min += padTotal(node.box, axis);
        switch (sizing(node.box, axis)) {
            .fit, .grow => |range| {
                set(&node.size, axis, clamp(content, range));
                // What it holds runs past a box that clips it, which may then shrink to its padding.
                const least = if (clips(node.box, axis)) padTotal(node.box, axis) else content_min;
                set(&node.min, axis, @min(least, range.max));
            },
            .fixed => |value| {
                set(&node.size, axis, value);
                set(&node.min, axis, value);
            },
            // Sized by its parent, which it adds nothing to.
            .percent => {
                set(&node.size, axis, 0);
                set(&node.min, axis, 0);
            },
        }
    }
}

/// Each parent's room along `axis` handed to its children, parents before their children: a share to
/// those sized by one, what is left to those that grow, what is lacking taken from those that can
/// shrink.
fn distribute(self: *Layout, axis: Axis) void {
    const nodes = self.nodes.items;
    for (nodes, 0..) |*node, index| {
        if (node.text != null) continue;
        if (node.box.floating) |floating| self.sizeFloating(@intCast(index), floating, axis);
        const inner = @max(get(node.size, axis) - padTotal(node.box, axis), 0);
        var children: FlowChildren = .init(nodes, @intCast(index));
        if (!isAlong(node.box, axis)) {
            while (children.next()) |child| {
                switch (sizing(child.box, axis)) {
                    .percent => |share| set(&child.size, axis, inner * share),
                    .grow => |range| set(&child.size, axis, clamp(inner, range)),
                    .fixed, .fit => {},
                }
                if (!clips(node.box, axis) and isShrinkable(child.box, axis) and get(child.size, axis) > inner)
                    set(&child.size, axis, @max(get(child.min, axis), inner));
            }
            continue;
        }
        var count: u32 = 0;
        while (children.next()) |_| count += 1;
        const gaps = if (count > 1) node.box.gap * @as(f32, @floatFromInt(count - 1)) else 0;
        var used: f32 = gaps;
        children = .init(nodes, @intCast(index));
        while (children.next()) |child| {
            if (sizing(child.box, axis) == .percent) set(&child.size, axis, @max(inner - gaps, 0) * sizing(child.box, axis).percent);
            used += get(child.size, axis);
        }
        const remaining = inner - used;
        if (remaining > 0) {
            growChildren(nodes, @intCast(index), axis, remaining);
        } else if (remaining < 0 and !clips(node.box, axis)) {
            shrinkChildren(nodes, @intCast(index), axis, remaining);
        }
    }
}

/// A floating box grown into, or sized by a share of, what it is attached to.
fn sizeFloating(self: *Layout, index: u32, floating: Floating, axis: Axis) void {
    const nodes = self.nodes.items;
    const node = &nodes[index];
    const room = switch (floating.to) {
        .parent => parent: {
            const parent = nodes[self.findParent(index)];
            break :parent @max(get(parent.size, axis) - padTotal(parent.box, axis), 0);
        },
        .canvas, .point => get(self.canvas, axis),
    };
    switch (sizing(node.box, axis)) {
        .grow => |range| set(&node.size, axis, clamp(room, range)),
        .percent => |share| set(&node.size, axis, room * share),
        .fit, .fixed => {},
    }
}

/// The box `index` is directly inside: the nearest before it whose subtree holds it.
fn findParent(self: *const Layout, index: u32) u32 {
    var candidate = index;
    while (candidate > 0) {
        candidate -= 1;
        if (self.nodes.items[candidate].end > index) return candidate;
    }
    unreachable; // the root has no parent and is never floating
}

/// `remaining` points handed to `parent`'s children that grow along `axis`: the smallest grown first,
/// up to the next smallest, so they even out; none past its range's max.
fn growChildren(nodes: []Node, parent: u32, axis: Axis, remaining_start: f32) void {
    var remaining = remaining_start;
    while (remaining > 1e-4) {
        var smallest = std.math.inf(f32);
        var second = std.math.inf(f32);
        var count: u32 = 0;
        var children: FlowChildren = .init(nodes, parent);
        while (children.next()) |child| {
            const range = switch (sizing(child.box, axis)) {
                .grow => |range| range,
                else => continue,
            };
            const size = get(child.size, axis);
            if (size >= range.max) continue;
            if (size < smallest) {
                second = smallest;
                smallest = size;
                count = 1;
            } else if (size == smallest) {
                count += 1;
            } else if (size < second) {
                second = size;
            }
        }
        if (count == 0) return;
        const add = @min(second - smallest, remaining / @as(f32, @floatFromInt(count)));
        const before = remaining;
        children = .init(nodes, parent);
        while (children.next()) |child| {
            const range = switch (sizing(child.box, axis)) {
                .grow => |range| range,
                else => continue,
            };
            const size = get(child.size, axis);
            if (size != smallest or size >= range.max) continue;
            const grown = @min(size + add, range.max);
            set(&child.size, axis, grown);
            remaining -= grown - size;
        }
        if (remaining == before) return; // too little left to move a size
    }
}

/// `-remaining` points taken from `parent`'s children that fit or grow along `axis`: the largest shrunk
/// first, down to the next largest, so they even out; none below what it holds at least.
fn shrinkChildren(nodes: []Node, parent: u32, axis: Axis, remaining_start: f32) void {
    var remaining = remaining_start;
    while (remaining < -1e-4) {
        var largest = -std.math.inf(f32);
        var second = -std.math.inf(f32);
        var count: u32 = 0;
        var children: FlowChildren = .init(nodes, parent);
        while (children.next()) |child| {
            if (!isShrinkable(child.box, axis)) continue;
            const size = get(child.size, axis);
            if (size <= get(child.min, axis)) continue;
            if (size > largest) {
                second = largest;
                largest = size;
                count = 1;
            } else if (size == largest) {
                count += 1;
            } else if (size > second) {
                second = size;
            }
        }
        if (count == 0) return;
        const take = @min(largest - second, -remaining / @as(f32, @floatFromInt(count)));
        const before = remaining;
        children = .init(nodes, parent);
        while (children.next()) |child| {
            if (!isShrinkable(child.box, axis)) continue;
            const size = get(child.size, axis);
            if (size != largest or size <= get(child.min, axis)) continue;
            const shrunk = @max(size - take, get(child.min, axis));
            set(&child.size, axis, shrunk);
            remaining += size - shrunk;
        }
        if (remaining == before) return;
    }
}

fn clips(box: Box, axis: Axis) bool {
    const clip = box.clip orelse return false;
    return switch (axis) {
        .x => clip.x,
        .y => clip.y,
    };
}

/// `clip` cut to `box` along the axes `by` clips.
fn cutClip(clip: ?math.AABB2f, box: math.AABB2f, by: Clip) ?math.AABB2f {
    const inf = std.math.inf(f32);
    var cut = clip orelse math.AABB2f{ .min = .{ .x = -inf, .y = -inf }, .max = .{ .x = inf, .y = inf } };
    if (by.x) {
        cut.min.x = @max(cut.min.x, box.min.x);
        cut.max.x = @min(cut.max.x, box.max.x);
    }
    if (by.y) {
        cut.min.y = @max(cut.min.y, box.min.y);
        cut.max.y = @min(cut.max.y, box.max.y);
    }
    return cut;
}

fn isShrinkable(box: Box, axis: Axis) bool {
    return switch (sizing(box, axis)) {
        .fit, .grow => true,
        .fixed, .percent => false,
    };
}

/// Every text's lines at its box's width.
fn wrapTexts(self: *Layout) std.mem.Allocator.Error!void {
    for (self.nodes.items) |*node| {
        const text = &(node.text orelse continue);
        text.first_line = @intCast(self.lines.items.len);
        try self.wrapText(text.*, node.size.x);
        text.line_count = @intCast(self.lines.items.len - text.first_line);
    }
}

fn wrapText(self: *Layout, text: TextNode, width: f32) std.mem.Allocator.Error!void {
    const string = self.strings.items[text.start..][0..text.len];
    var paragraphs = std.mem.splitScalar(u8, string, '\n');
    while (paragraphs.next()) |paragraph| {
        const paragraph_start = text.start + (@intFromPtr(paragraph.ptr) - @intFromPtr(string.ptr));
        if (text.wrap == .newlines or measure(text.font, paragraph) * text.size <= width + 1e-3) {
            try self.appendLine(text, paragraph_start, paragraph_start + paragraph.len);
            continue;
        }
        // Words added to the line while it fits; a word that does not starts the next, its spaces
        // before it dropped. A first word wider than the line stays on it, overflowing.
        var line_start: usize = 0;
        var line_end: usize = 0;
        var has_word = false;
        var cursor: usize = 0;
        while (cursor < paragraph.len) {
            var word_start = cursor;
            while (word_start < paragraph.len and paragraph[word_start] == ' ') word_start += 1;
            if (word_start == paragraph.len) break;
            const word_end = std.mem.indexOfScalarPos(u8, paragraph, word_start, ' ') orelse paragraph.len;
            if (has_word and measure(text.font, paragraph[line_start..word_end]) * text.size > width + 1e-3) {
                try self.appendLine(text, paragraph_start + line_start, paragraph_start + line_end);
                line_start = word_start;
            }
            has_word = true;
            line_end = word_end;
            cursor = word_end;
        }
        try self.appendLine(text, paragraph_start + line_start, paragraph_start + line_end);
    }
}

fn appendLine(self: *Layout, text: TextNode, start: usize, end: usize) std.mem.Allocator.Error!void {
    const width = measure(text.font, self.strings.items[start..end]) * text.size;
    try self.lines.append(self.allocator, .{ .start = @intCast(start), .end = @intCast(end), .width = width });
}

/// Every box's top-left, parents before their children: the flow along each parent's direction in
/// its alignment, and each floating box against what it is attached to.
fn place(self: *Layout) void {
    const nodes = self.nodes.items;
    nodes[0].position = .{ .x = 0, .y = 0 };
    for (nodes, 0..) |node, index| {
        if (node.text != null) continue;
        const along: Axis = if (node.box.direction == .left_to_right) .x else .y;
        const across: Axis = if (along == .x) .y else .x;
        const alignment: math.Vec2f = .{
            .x = switch (node.box.alignment.x) {
                .left => 0,
                .center => 0.5,
                .right => 1,
            },
            .y = switch (node.box.alignment.y) {
                .top => 0,
                .center => 0.5,
                .bottom => 1,
            },
        };
        var used: f32 = 0;
        var widest: f32 = 0;
        var count: u32 = 0;
        var children: FlowChildren = .init(nodes, @intCast(index));
        while (children.next()) |child| {
            used += get(child.size, along);
            widest = @max(widest, get(child.size, across));
            count += 1;
        }
        if (count > 1) used += node.box.gap * @as(f32, @floatFromInt(count - 1));
        set(&nodes[index].content, along, used + padTotal(node.box, along));
        set(&nodes[index].content, across, widest + padTotal(node.box, across));
        // Where what it holds is cut: its own clip, cut to it along the axes it clips.
        const inner_clip = if (node.box.clip) |clip| cutClip(node.clip, node.rect(), clip) else node.clip;
        const offset = if (node.box.clip) |clip| math.Vec2f{
            .x = if (clip.x) clip.offset.x else 0,
            .y = if (clip.y) clip.offset.y else 0,
        } else math.Vec2f{ .x = 0, .y = 0 };
        const inner_along = get(node.size, along) - padTotal(node.box, along);
        const inner_across = get(node.size, across) - padTotal(node.box, across);
        var cursor = get(node.position, along) + padStart(node.box, along) + @max(inner_along - used, 0) * get(alignment, along) - get(offset, along);
        const across_start = get(node.position, across) + padStart(node.box, across) - get(offset, across);
        children = .init(nodes, @intCast(index));
        while (children.next()) |child| {
            set(&child.position, along, cursor);
            set(&child.position, across, across_start + @max(inner_across - get(child.size, across), 0) * get(alignment, across));
            child.clip = inner_clip;
            cursor += get(child.size, along) + node.box.gap;
        }
        // Its floating children, against it or the canvas.
        var child_index: u32 = @intCast(index + 1);
        while (child_index < node.end) {
            const child = &nodes[child_index];
            child_index = child.end;
            const floating = child.box.floating orelse continue;
            // Attached to its parent, it is cut as the parent's flow is; elsewhere, by nothing.
            child.clip = if (floating.to == .parent) inner_clip else null;
            const target: math.AABB2f = switch (floating.to) {
                .parent => node.rect(),
                .canvas => .{ .min = .{ .x = 0, .y = 0 }, .max = self.canvas },
                .point => |point| .{ .min = point, .max = point },
            };
            const at = findAnchorFraction(floating.target_anchor);
            const own = findAnchorFraction(floating.anchor);
            var position: math.Vec2f = .{
                .x = target.min.x + (target.max.x - target.min.x) * at.x + floating.offset.x - child.size.x * own.x,
                .y = target.min.y + (target.max.y - target.min.y) * at.y + floating.offset.y - child.size.y * own.y,
            };
            if (floating.stay_on_canvas) {
                position.x = @max(@min(position.x, self.canvas.x - child.size.x), 0);
                position.y = @max(@min(position.y, self.canvas.y - child.size.y), 0);
            }
            child.position = position;
        }
    }
}

/// The root, then every floating box by its z, among one z in the order declared.
fn orderRoots(self: *Layout) std.mem.Allocator.Error!void {
    try self.roots.append(self.allocator, 0);
    for (self.nodes.items, 0..) |node, index| {
        if (node.box.floating != null) try self.roots.append(self.allocator, @intCast(index));
    }
    std.mem.sort(u32, self.roots.items[1..], self.nodes.items, struct {
        fn isLower(nodes: []const Node, a: u32, b: u32) bool {
            return nodes[a].box.floating.?.z < nodes[b].box.floating.?.z;
        }
    }.isLower);
}

const testing = struct {
    const font = text_layout.testing.font;

    fn rectOf(layout: *const Layout, index: u32) math.AABB2f {
        return layout.nodes.items[index].rect();
    }

    fn expectRect(expected: [4]f32, actual: math.AABB2f) !void {
        try std.testing.expectApproxEqAbs(expected[0], actual.min.x, 1e-3);
        try std.testing.expectApproxEqAbs(expected[1], actual.min.y, 1e-3);
        try std.testing.expectApproxEqAbs(expected[2], actual.max.x, 1e-3);
        try std.testing.expectApproxEqAbs(expected[3], actual.max.y, 1e-3);
    }

    fn fixed(width: f32, height: f32) Box {
        return .{ .width = .{ .fixed = width }, .height = .{ .fixed = height } };
    }
};

test "a box fits what it holds, with its padding and the gaps between, along and across its direction" {
    var layout: Layout = .init(std.testing.allocator);
    defer layout.deinit();
    try layout.reset(.{ .x = 800, .y = 600 });
    const row = try layout.open(.{ .padding = .{ .left = 1, .right = 2, .top = 3, .bottom = 4 }, .gap = 5 });
    const a = try layout.open(testing.fixed(10, 20));
    layout.close();
    const b = try layout.open(testing.fixed(30, 8));
    layout.close();
    layout.close();
    try layout.solve();
    // 1 + 10 + 5 + 30 + 2 wide, 3 + 20 + 4 tall, at the canvas's top-left.
    try testing.expectRect(.{ 0, 0, 48, 27 }, testing.rectOf(&layout, row));
    try testing.expectRect(.{ 1, 3, 11, 23 }, testing.rectOf(&layout, a));
    try testing.expectRect(.{ 16, 3, 46, 11 }, testing.rectOf(&layout, b));
}

test "what grows shares the room left, the smallest grown first, and none past its max" {
    var layout: Layout = .init(std.testing.allocator);
    defer layout.deinit();
    try layout.reset(.{ .x = 800, .y = 600 });
    _ = try layout.open(.{ .width = .{ .fixed = 120 } });
    _ = try layout.open(testing.fixed(20, 5));
    layout.close();
    // At 10, 30 and 20, 40 points left: the first grows to 20, then it and the third toward 30 — the
    // third held at 25 — then the first two share the last 15.
    const a = try layout.open(.{ .width = .{ .grow = .{ .min = 10 } } });
    layout.close();
    const b = try layout.open(.{ .width = .{ .grow = .{ .min = 30 } } });
    layout.close();
    const c = try layout.open(.{ .width = .{ .grow = .{ .min = 20, .max = 25 } } });
    layout.close();
    layout.close();
    try layout.solve();
    try testing.expectRect(.{ 20, 0, 57.5, 0 }, testing.rectOf(&layout, a));
    try testing.expectRect(.{ 57.5, 0, 95, 0 }, testing.rectOf(&layout, b));
    try testing.expectRect(.{ 95, 0, 120, 0 }, testing.rectOf(&layout, c));
}

test "a box's least size yields to a parent too small, never what it holds" {
    var layout: Layout = .init(std.testing.allocator);
    defer layout.deinit();
    try layout.reset(.{ .x = 800, .y = 600 });
    _ = try layout.open(.{ .width = .{ .fixed = 50 }, .direction = .top_to_bottom });
    const bar = try layout.open(.{ .width = .{ .grow = .{ .min = 80 } } });
    layout.close();
    const holder = try layout.open(.{ .width = .{ .fit = .{ .min = 80 } } });
    const block = try layout.open(testing.fixed(60, 1));
    layout.close();
    layout.close();
    layout.close();
    const free = try layout.open(.{ .width = .{ .grow = .{ .min = 80 } } });
    layout.close();
    try layout.solve();
    try std.testing.expectApproxEqAbs(@as(f32, 50), testing.rectOf(&layout, bar).max.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 60), testing.rectOf(&layout, holder).max.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 60), testing.rectOf(&layout, block).max.x, 1e-3);
    // Across the canvas, which has the room.
    try std.testing.expectApproxEqAbs(@as(f32, 800), testing.rectOf(&layout, free).max.x, 1e-3);
}

test "a share is of the parent's inside less its gaps, and across its direction a grown box fills it" {
    var layout: Layout = .init(std.testing.allocator);
    defer layout.deinit();
    try layout.reset(.{ .x = 800, .y = 600 });
    _ = try layout.open(.{ .width = .{ .fixed = 110 }, .height = .{ .fixed = 50 }, .padding = .all(5), .gap = 10 });
    const quarter = try layout.open(.{ .width = .{ .percent = 0.25 }, .height = .{ .grow = .{} } });
    layout.close();
    const half = try layout.open(.{ .width = .{ .percent = 0.5 }, .height = .{ .percent = 0.5 } });
    layout.close();
    layout.close();
    try layout.solve();
    // Inside: 100 by 40, less one gap: 90 to share.
    try testing.expectRect(.{ 5, 5, 27.5, 45 }, testing.rectOf(&layout, quarter));
    try testing.expectRect(.{ 37.5, 5, 82.5, 25 }, testing.rectOf(&layout, half));
}

test "what lacks room shrinks the largest first, a text down to its longest word, and wraps" {
    var layout: Layout = .init(std.testing.allocator);
    defer layout.deinit();
    try layout.reset(.{ .x = 800, .y = 600 });
    // "AA AA AA" at 10 points to the em: 10 a word, 2.5 a space, 35 in all; a box of 20 inside holds
    // one word to a line.
    const column = try layout.open(.{ .width = .{ .fixed = 20 }, .direction = .top_to_bottom });
    const text = try layout.addText(.{ .string = "AA AA AA", .font = testing.font(), .size = 10 });
    layout.close();
    // Beside a fixed box in a row too narrow for both, a text's room is taken first, but never past its
    // longest word.
    const row = try layout.open(.{ .width = .{ .fixed = 20 } });
    const stubborn = try layout.addText(.{ .string = "AA AA", .font = testing.font(), .size = 10 });
    const block = try layout.open(testing.fixed(15, 1));
    layout.close();
    layout.close();
    try layout.solve();
    try std.testing.expectEqual(@as(usize, 3), layout.textLines(text).len);
    for (layout.textLines(text)) |line| {
        try std.testing.expectEqualStrings("AA", layout.lineString(line));
        try std.testing.expectApproxEqAbs(@as(f32, 10), line.width, 1e-4);
    }
    // Three lines: 0.9 + 0.3 + 2 × 1.2 em.
    try testing.expectRect(.{ 0, 0, 20, 36 }, testing.rectOf(&layout, text));
    try std.testing.expectApproxEqAbs(@as(f32, 36), testing.rectOf(&layout, column).max.y, 1e-3);
    try testing.expectRect(.{ 0, 36, 10, 60 }, testing.rectOf(&layout, stubborn));
    try testing.expectRect(.{ 10, 36, 25, 37 }, testing.rectOf(&layout, block));
    _ = row;
}

test "a text wide enough is one line, and only a newline breaks one that wraps at newlines" {
    var layout: Layout = .init(std.testing.allocator);
    defer layout.deinit();
    try layout.reset(.{ .x = 800, .y = 600 });
    _ = try layout.open(.{ .width = .{ .fixed = 20 } });
    const kept = try layout.addText(.{ .string = "AA AA\nA", .font = testing.font(), .size = 10, .wrap = .newlines });
    layout.close();
    const free = try layout.addText(.{ .string = "AA AA", .font = testing.font(), .size = 10 });
    try layout.solve();
    try std.testing.expectEqual(@as(usize, 2), layout.textLines(kept).len);
    try std.testing.expectEqualStrings("AA AA", layout.lineString(layout.textLines(kept)[0]));
    try std.testing.expectEqual(@as(usize, 1), layout.textLines(free).len);
    try std.testing.expectApproxEqAbs(@as(f32, 22.5), testing.rectOf(&layout, free).max.x, 1e-4);
}

test "what a box holds is aligned in its room to spare, along its direction together and across each" {
    var layout: Layout = .init(std.testing.allocator);
    defer layout.deinit();
    try layout.reset(.{ .x = 800, .y = 600 });
    _ = try layout.open(.{ .width = .{ .fixed = 100 }, .height = .{ .fixed = 40 }, .gap = 10, .alignment = .{ .x = .center, .y = .bottom } });
    const a = try layout.open(testing.fixed(20, 10));
    layout.close();
    const b = try layout.open(testing.fixed(30, 20));
    layout.close();
    layout.close();
    try layout.solve();
    // 60 used of 100: 20 either side.
    try testing.expectRect(.{ 20, 30, 40, 40 }, testing.rectOf(&layout, a));
    try testing.expectRect(.{ 50, 20, 80, 40 }, testing.rectOf(&layout, b));
}

test "a floating box is placed against what it is attached to, outside the flow, and kept on the canvas if asked" {
    var layout: Layout = .init(std.testing.allocator);
    defer layout.deinit();
    try layout.reset(.{ .x = 200, .y = 100 });
    const holder = try layout.open(testing.fixed(50, 40));
    const badge = try layout.open(.{ .width = .{ .fixed = 10 }, .height = .{ .fixed = 6 }, .floating = .{ .anchor = .bottom_right, .target_anchor = .bottom_right, .offset = .{ .x = -2, .y = -2 } } });
    layout.close();
    layout.close();
    const corner = try layout.open(.{ .width = .{ .fixed = 30 }, .height = .{ .fixed = 10 }, .floating = .{ .to = .canvas, .anchor = .right, .target_anchor = .right, .offset = .{ .x = -16, .y = 0 } } });
    layout.close();
    const after = try layout.open(testing.fixed(5, 5));
    layout.close();
    const tip = try layout.open(.{ .width = .{ .fixed = 30 }, .height = .{ .fixed = 10 }, .floating = .{ .to = .{ .point = .{ .x = 190, .y = 95 } }, .stay_on_canvas = true } });
    layout.close();
    const wide = try layout.open(.{ .width = .{ .grow = .{} }, .height = .{ .fixed = 4 }, .floating = .{ .to = .canvas, .target_anchor = .bottom_left, .anchor = .bottom_left } });
    layout.close();
    try layout.solve();
    // In the holder's bottom-right, 2 in; the box after the holder is placed as if neither the badge
    // nor the box floating before it were there.
    try testing.expectRect(.{ 0, 0, 50, 40 }, testing.rectOf(&layout, holder));
    try testing.expectRect(.{ 38, 32, 48, 38 }, testing.rectOf(&layout, badge));
    try testing.expectRect(.{ 0, 40, 5, 45 }, testing.rectOf(&layout, after));
    // The middle of its right edge 16 in from the canvas's.
    try testing.expectRect(.{ 154, 45, 184, 55 }, testing.rectOf(&layout, corner));
    // Pushed back onto the canvas from (190, 95).
    try testing.expectRect(.{ 170, 90, 200, 100 }, testing.rectOf(&layout, tip));
    // Grown across the canvas it is attached to.
    try testing.expectRect(.{ 0, 96, 200, 100 }, testing.rectOf(&layout, wide));
}

test "a box that clips lets what it holds run past its edge, moved by its offset, and shrinks to its padding" {
    var layout: Layout = .init(std.testing.allocator);
    defer layout.deinit();
    try layout.reset(.{ .x = 800, .y = 600 });
    _ = try layout.open(.{ .width = .{ .fixed = 100 }, .height = .{ .fixed = 50 }, .direction = .top_to_bottom });
    _ = try layout.open(testing.fixed(10, 10));
    layout.close();
    const area = try layout.open(.{
        .width = .{ .grow = .{} },
        .height = .{ .grow = .{} },
        .padding = .{ .top = 2 },
        .direction = .top_to_bottom,
        .clip = .{ .y = true, .offset = .{ .x = 0, .y = 15 } },
    });
    var rows: [3]u32 = undefined;
    for (&rows) |*row| {
        row.* = try layout.open(.{ .width = .{ .grow = .{} }, .height = .{ .fixed = 20 } });
        layout.close();
    }
    // A box that could shrink to nothing, never shrunk by the area that clips it.
    const spare = try layout.open(.{ .width = .{ .grow = .{} }, .height = .{ .grow = .{ .min = 30 } } });
    layout.close();
    const badge = try layout.open(.{ .width = .{ .fixed = 4 }, .height = .{ .fixed = 4 }, .floating = .{} });
    layout.close();
    const tip = try layout.open(.{ .width = .{ .fixed = 4 }, .height = .{ .fixed = 4 }, .floating = .{ .to = .canvas } });
    layout.close();
    layout.close();
    layout.close();
    try layout.solve();
    // What it holds is 2 + 60 + 30 tall, more than the 40 its parent leaves: it shrinks to 40, they
    // keep their sizes, 15 points up from where they would start.
    try testing.expectRect(.{ 0, 10, 100, 50 }, testing.rectOf(&layout, area));
    try std.testing.expectApproxEqAbs(@as(f32, 92), layout.nodes.items[area].content.y, 1e-3);
    try testing.expectRect(.{ 0, 57, 100, 87 }, testing.rectOf(&layout, spare));
    for (rows, 0..) |row, at| {
        const top = 10 + 2 - 15 + 20 * @as(f32, @floatFromInt(at));
        try testing.expectRect(.{ 0, top, 100, top + 20 }, testing.rectOf(&layout, row));
        // Cut to the area along y alone.
        const clip = layout.nodes.items[row].clip.?;
        try std.testing.expectEqual(@as(f32, 10), clip.min.y);
        try std.testing.expectEqual(@as(f32, 50), clip.max.y);
        try std.testing.expect(std.math.isInf(clip.max.x) and std.math.isInf(clip.min.x));
    }
    // Its floating box attached to it stays put and is cut with what it holds; one on the canvas is cut
    // by nothing; the area itself, by nothing.
    try testing.expectRect(.{ 0, 10, 4, 14 }, testing.rectOf(&layout, badge));
    try std.testing.expect(layout.nodes.items[badge].clip != null);
    try std.testing.expectEqual(@as(?math.AABB2f, null), layout.nodes.items[tip].clip);
    try std.testing.expectEqual(@as(?math.AABB2f, null), layout.nodes.items[area].clip);
}

test "a box inside two that clip is cut to both" {
    var layout: Layout = .init(std.testing.allocator);
    defer layout.deinit();
    try layout.reset(.{ .x = 800, .y = 600 });
    _ = try layout.open(.{ .width = .{ .fixed = 50 }, .height = .{ .fixed = 50 }, .clip = .{ .x = true, .y = true } });
    _ = try layout.open(.{ .width = .{ .fixed = 100 }, .height = .{ .fixed = 30 }, .padding = .{ .left = 20 }, .clip = .{ .y = true, .offset = .{ .x = 0, .y = 0 } } });
    const inner = try layout.open(testing.fixed(100, 100));
    layout.close();
    layout.close();
    layout.close();
    try layout.solve();
    try testing.expectRect(.{ 0, 0, 50, 30 }, layout.nodes.items[inner].clip.?);
}

test "roots are drawn by their z, among one z in the order declared, each without its floating boxes" {
    var layout: Layout = .init(std.testing.allocator);
    defer layout.deinit();
    try layout.reset(.{ .x = 200, .y = 100 });
    const top = try layout.open(.{ .floating = .{ .to = .canvas, .z = 5 } });
    layout.close();
    const window = try layout.open(.{ .floating = .{ .to = .canvas } });
    const inside = try layout.open(.{});
    layout.close();
    const badge = try layout.open(.{ .floating = .{} });
    layout.close();
    const last = try layout.open(.{});
    layout.close();
    layout.close();
    const later = try layout.open(.{ .floating = .{ .to = .canvas } });
    layout.close();
    try layout.solve();
    try std.testing.expectEqualSlices(u32, &.{ 0, window, badge, later, top }, layout.roots.items);
    var order: std.ArrayList(u32) = .empty;
    defer order.deinit(std.testing.allocator);
    var index: ?u32 = window;
    while (index) |at| : (index = layout.nextInRoot(window, at)) try order.append(std.testing.allocator, at);
    try std.testing.expectEqualSlices(u32, &.{ window, inside, last }, order.items);
}

test "out of memory at any allocation leaves the layout to be reset" {
    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = fail_index });
        var layout: Layout = .init(failing.allocator());
        defer layout.deinit();
        const result = build: {
            layout.reset(.{ .x = 100, .y = 100 }) catch |err| break :build err;
            _ = layout.open(.{ .width = .{ .fixed = 20 } }) catch |err| break :build err;
            _ = layout.addText(.{ .string = "AA AA AA", .font = testing.font(), .size = 10 }) catch |err| break :build err;
            layout.close();
            layout.solve() catch |err| break :build err;
        };
        if (result) |_| {
            try std.testing.expect(!failing.has_induced_failure);
            break;
        } else |err| try std.testing.expectEqual(error.OutOfMemory, err);
    }
}
