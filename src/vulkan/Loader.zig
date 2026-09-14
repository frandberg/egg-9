const std = @import("std");
const builtin = @import("builtin");
const vk = @import("vulkan");
const wsi = @import("window_system_integration.zig");
const config = @import("config");

const bare_lib_filename = switch (builtin.os.tag) {
    .macos => "libvulkan.1.dylib",
    .linux => "libvulkan.so.1",
    .windows => "vulkan-1.dll",
    else => @compileError("unsupported Vulkan platform"),
};

// Typical LunarG SDK layout. Verified against build/install.zig's own
// `$VULKAN_SDK/lib/libvulkan.1.dylib` resolution for macOS; Linux/Windows are
// best-effort since nothing else in this repo installs for those platforms yet.
const sdk_subdir = switch (builtin.os.tag) {
    .macos, .linux => "lib",
    .windows => "Bin",
    else => @compileError("unsupported Vulkan platform"),
};

const moltenvk_filename = "libMoltenVK.dylib";

const Loader = @This();

lib: std.DynLib,
getInstanceProcAddr: vk.PfnGetInstanceProcAddr,

pub const InstallMode = struct {
    portable: bool,
    dist: bool,
};

pub fn init(wsi_api: ?config.WindowSystemApi, mode: InstallMode, allocator: std.mem.Allocator, sdk_root: ?[]const u8) !Loader {
    var lib = try openVulkanLibrary(mode, allocator, sdk_root);
    errdefer lib.close();

    const getInstanceProcAddr = lib.lookup(vk.PfnGetInstanceProcAddr, "vkGetInstanceProcAddr") orelse return error.LoaderFnNotFound;

    if (wsi_api) |api| {
        wsi.init(api, getInstanceProcAddr);
    }

    return .{
        .lib = lib,
        .getInstanceProcAddr = getInstanceProcAddr,
    };
}

fn openVulkanLibrary(mode: InstallMode, allocator: std.mem.Allocator, sdk_root: ?[]const u8) !std.DynLib {
    if (!mode.portable) {
        const root = sdk_root orelse return error.VulkanSdkNotSet;
        const path = try std.fs.path.join(allocator, &.{ root, sdk_subdir, bare_lib_filename });
        defer allocator.free(path);
        return std.DynLib.open(path);
    }

    if (builtin.os.tag == .macos) {
        // install.zig always bundles libvulkan.1.dylib and libMoltenVK.dylib
        // together for non-dist portable builds, and only libMoltenVK.dylib
        // for dist builds - pick the one that's actually there directly
        // instead of probing.
        if (mode.dist) {
            return std.DynLib.open("@rpath/" ++ moltenvk_filename);
        }
        return std.DynLib.open("@rpath/" ++ bare_lib_filename);
    }

    return std.DynLib.open(bare_lib_filename);
}

pub fn deinit(self: *Loader) void {
    self.lib.close();
}
