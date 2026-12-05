const std = @import("std");
const builtin = @import("builtin");
const vk = @import("vulkan");
const DynamicLibrary = @import("utils").DynamicLibrary;

const bare_lib_filename = switch (builtin.os.tag) {
    .macos => "libvulkan.1.dylib",
    .linux => "libvulkan.so.1",
    .windows => "vulkan-1.dll",
    else => @compileError("unsupported Vulkan platform"),
};

// macOS only: no system Vulkan there, so the library is the SDK's — MoltenVK behind the Khronos
// loader, for the device tests.
const sdk_subdir = "lib";

const Loader = @This();

lib: DynamicLibrary,
getInstanceProcAddr: vk.PfnGetInstanceProcAddr,

/// What `init` fails with: opening the Vulkan library, and an SDK not named or a library with no
/// `vkGetInstanceProcAddr`.
pub const InitError = DynamicLibrary.OpenError || std.mem.Allocator.Error || error{ VulkanSdkNotSet, InstanceProcAddrNotFound };

/// Opens the Vulkan loader: on Windows and Linux the system's, by bare name, so the OS search order
/// applies; on macOS the one in `sdk_root`'s `lib/`, `$VULKAN_SDK` — the device tests', since a
/// program for macOS is built on Metal. `sdk_root` is read on macOS alone.
pub fn init(allocator: std.mem.Allocator, sdk_root: ?[]const u8) InitError!Loader {
    var lib = try openVulkanLibrary(allocator, sdk_root);
    errdefer lib.close();

    const getInstanceProcAddr = lib.lookup(vk.PfnGetInstanceProcAddr, "vkGetInstanceProcAddr") orelse return error.InstanceProcAddrNotFound;

    return .{ .lib = lib, .getInstanceProcAddr = getInstanceProcAddr };
}

fn openVulkanLibrary(allocator: std.mem.Allocator, sdk_root: ?[]const u8) !DynamicLibrary {
    if (builtin.os.tag == .macos) {
        const root = sdk_root orelse return error.VulkanSdkNotSet;
        const path = try std.fs.path.join(allocator, &.{ root, sdk_subdir, bare_lib_filename });
        defer allocator.free(path);
        return DynamicLibrary.open(allocator, path);
    }
    // `VULKAN_SDK` is ignored on purpose elsewhere: the SDK ships no loader there
    // (`src/vulkan/CLAUDE.md`, loader resolution).
    return DynamicLibrary.open(allocator, bare_lib_filename);
}

pub fn deinit(self: *Loader) void {
    self.lib.close();
}

test "on macOS no library is named without an SDK" {
    // Elsewhere the library is opened by bare name and `sdk_root` is not read.
    if (builtin.os.tag != .macos) return error.SkipZigTest;
    try std.testing.expectError(error.VulkanSdkNotSet, init(std.testing.allocator, null));
}
