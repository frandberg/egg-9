pub const Context = @import("Context.zig");
pub const Surface = @import("Surface.zig");
pub const SurfaceHandle = Surface.Handle;
const fmt = @import("format.zig");

pub const Format = fmt.Format;
pub const Buffer = @import("Buffer.zig");
pub const Texture = @import("Texture.zig");
pub const Sampler = @import("Sampler.zig");
pub const ShaderData = @import("ShaderData.zig");
pub const ShaderConstants = @import("ShaderConstants.zig");
pub const Limits = @import("Limits.zig");
/// The kind-neutral handle a staged write is tracked by, aliased as `Buffer.WriteHandle` and
/// `Texture.WriteHandle`. Named here too because the backend's write store is generic over both.
pub const Write = @import("Write.zig");
pub const OffscreenTarget = @import("OffscreenTarget.zig");

pub const PipelineLayout = @import("PipelineLayout.zig");
pub const Pipeline = @import("Pipeline.zig");

pub const Config = @import("config").GraphicsConfig;
