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

// macOS only: the one platform whose library comes from the SDK. Matches `build/app/install.zig`'s
// own `$VULKAN_SDK/lib/libvulkan.1.dylib`.
const sdk_subdir = "lib";

const moltenvk_filename = "libMoltenVK.dylib";

const Loader = @This();

lib: DynamicLibrary,
getInstanceProcAddr: vk.PfnGetInstanceProcAddr,
/// Whether a Khronos loader sits between this backend and the driver, rather than an ICD opened
/// directly.
///
/// Instance creation reads it: layers and `VK_KHR_portability_enumeration` are *loader* features,
/// so requesting either against a bare ICD fails instance creation outright. A dist build on macOS
/// bundles only MoltenVK, so it is exactly that case — see `openVulkanLibrary`.
has_loader: bool,

/// How the program is installed, which on macOS says where its Vulkan library is: `default` opens the
/// one in `$VULKAN_SDK`, `portable` the loader bundled beside it, `dist` the bundled MoltenVK alone,
/// with no loader. Elsewhere the system's loader, whatever the kind.
pub const InstallationKind = enum { default, portable, dist };

/// What `init` fails with: opening the Vulkan library, and an SDK not named or a library with no
/// `vkGetInstanceProcAddr`.
pub const InitError = DynamicLibrary.OpenError || std.mem.Allocator.Error || error{ VulkanSdkNotSet, InstanceProcAddrNotFound };

pub fn init(kind: InstallationKind, allocator: std.mem.Allocator, sdk_root: ?[]const u8) InitError!Loader {
    var opened = try openVulkanLibrary(kind, allocator, sdk_root);
    errdefer opened.lib.close();

    const getInstanceProcAddr = opened.lib.lookup(vk.PfnGetInstanceProcAddr, "vkGetInstanceProcAddr") orelse return error.InstanceProcAddrNotFound;

    return .{
        .lib = opened.lib,
        .getInstanceProcAddr = getInstanceProcAddr,
        .has_loader = opened.has_loader,
    };
}

const OpenedLibrary = struct {
    lib: DynamicLibrary,
    has_loader: bool,
};

fn openVulkanLibrary(kind: InstallationKind, allocator: std.mem.Allocator, sdk_root: ?[]const u8) !OpenedLibrary {
    if (builtin.os.tag == .macos) {
        // No system Vulkan here: the library comes from the SDK or out of the bundle. `install.zig`
        // bundles `libvulkan.1.dylib` and `libMoltenVK.dylib` together for a portable build and only
        // `libMoltenVK.dylib` for a dist one, so the kind says which is there; no probing.
        switch (kind) {
            .default => {
                const root = sdk_root orelse return error.VulkanSdkNotSet;
                const path = try std.fs.path.join(allocator, &.{ root, sdk_subdir, bare_lib_filename });
                defer allocator.free(path);
                return .{ .lib = try DynamicLibrary.open(allocator, path), .has_loader = true };
            },
            .portable => return .{ .lib = try DynamicLibrary.open(allocator, "@rpath/" ++ bare_lib_filename), .has_loader = true },
            // MoltenVK is an ICD, not a loader: no layers, no portability enumeration.
            .dist => return .{ .lib = try DynamicLibrary.open(allocator, "@rpath/" ++ moltenvk_filename), .has_loader = false },
        }
    }

    // Windows and Linux: the loader is a system component, opened by bare name so the OS search
    // order applies. `VULKAN_SDK` is ignored on purpose — the SDK ships no loader here
    // (`src/vulkan/CLAUDE.md`, loader resolution).
    return .{ .lib = try DynamicLibrary.open(allocator, bare_lib_filename), .has_loader = true };
}

pub fn deinit(self: *Loader) void {
    self.lib.close();
}

test "a default install on macOS names no library without an SDK" {
    // Elsewhere the library is opened by bare name and `sdk_root` is not read.
    if (builtin.os.tag != .macos) return error.SkipZigTest;
    try std.testing.expectError(error.VulkanSdkNotSet, init(.default, std.testing.allocator, null));
}
