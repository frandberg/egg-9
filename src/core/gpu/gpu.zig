//! The GPU device interface (`Context`) and the handles, descriptions and formats it takes.

pub const Context = @import("Context.zig");
pub const Surface = @import("surface.zig");
const fmt = @import("format.zig");

pub const Format = fmt.Format;
pub const Buffer = @import("buffer.zig");
pub const Texture = @import("texture.zig");
pub const Sampler = @import("sampler.zig");
pub const ShaderConstants = @import("shader_constants.zig");
pub const Limits = @import("Limits.zig");
/// The kind-neutral handle a staged write — a buffer's or a texture's — is tracked by: one handle type,
/// because the backend's write store is generic over both.
pub const Write = @import("write.zig");
pub const OffscreenTarget = @import("offscreen_target.zig");
pub const Samples = @import("samples.zig").Samples;
pub const PassTimes = @import("pass_times.zig");
pub const Counters = @import("counters.zig");

pub const PipelineLayout = @import("pipeline_layout.zig");
pub const Pipeline = @import("pipeline.zig");
