//! The Log panel: what the program logged (`log_sink.zig`).

const std = @import("std");
const imgui = @import("imgui_integration");
const program_log = @import("log_sink.zig");
const panels = @import("../ui/panels.zig");
const theme = @import("../ui/theme.zig");

const ig = imgui.ig;

const Log = @This();

/// The copy of the program's log the panel draws, taken under its lock each frame.
lines: [program_log.Buffer.lines_kept]program_log.Buffer.Line = undefined,
show_debug: bool = false,

/// The program's log — the editor's own messages, the engine's, and the game's while it plays — newest
/// at the bottom, following it while scrolled to the bottom.
pub fn show(self: *Log, io: std.Io, open: *bool) void {
    defer ig.end();
    if (!ig.begin(panels.title(.log), open, .{})) return;
    if (ig.button("Clear")) program_log.buffer.clear(io);
    ig.sameLine();
    _ = ig.checkbox("Debug", &self.show_debug);
    ig.separator();
    if (!ig.beginChild("##lines", .{ .x = 0, .y = 0 }, .{}, .{ .horizontal_scrollbar = true })) {
        ig.endChild();
        return;
    }
    defer ig.endChild();
    const following = ig.getScrollY() >= ig.getScrollMaxY();
    for (program_log.buffer.snapshot(io, &self.lines)) |*line| {
        const colour: ig.Vec4 = switch (line.level) {
            .err => theme.error_text,
            .warn => theme.log_warning,
            .info => theme.log_info,
            .debug => if (self.show_debug) theme.log_debug else continue,
        };
        ig.pushStyleColorImVec4(.text, colour);
        ig.textUnformattedEx(line.text().ptr, line.text().ptr + line.text().len);
        ig.popStyleColor();
    }
    if (following) ig.setScrollHereY(1);
}
