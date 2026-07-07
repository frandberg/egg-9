const math = @import("math");
const Attachment = @import("Attachment.zig");

pub const Desc = struct {
    attachment: []const Attachment,
    viewport: math.Viewport,
    size: math.Size2Du,
};
