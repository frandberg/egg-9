pub const Asset = @import("Asset.zig");
pub const Registry = @import("Registry.zig");
const manager = @import("Manager.zig");

pub const Config = manager.Config;
pub const Manager = manager.Manager;

pub const Kind = Asset.Kind;
pub const Handle = Asset.Handle;
pub const Info = Asset.Info;
pub const TextureHandle = Asset.TextureHandle;
pub const ShaderHandle = Asset.ShaderHandle;
