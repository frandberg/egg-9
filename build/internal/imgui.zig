//! How Dear ImGui is built (`build/CLAUDE.md`, Dear ImGui): ImGui compiled from source with the C
//! wrapper dear_bindings made of it, the Zig bindings generated from the wrapper's description, ImGuizmo
//! against the same ImGui, and the step that regenerates the wrapper. The one place that knows the
//! layout of `src/tools/imgui_bindings/` and which headers are wrapped.

const std = @import("std");

/// How Dear ImGui is compiled — ImGui, its C wrapper and ImGuizmo alike. ImGuizmo reads ImGui's
/// structs directly (`imgui_internal.h`), so a different `IMGUI_USER_CONFIG`,
/// `IMGUI_DISABLE_OBSOLETE_FUNCTIONS` or `IMGUI_USE_WCHAR32` would change their layouts with no error.
const flags: []const []const u8 = &.{
    "-fno-exceptions",
    "-fno-rtti",
    "-fno-threadsafe-statics",
    "-DIMGUI_USER_CONFIG=\"imconfig_zig.h\"",
    "-DIMGUI_DISABLE_OBSOLETE_FUNCTIONS=1",
    "-DIMGUI_USE_WCHAR32=1",
};

/// Where Dear ImGui's bindings live: the generator, its templates, the C wrapper dear_bindings made
/// and the config every ImGui source is compiled with (`src/tools/imgui_bindings/CLAUDE.md`).
const bindings_dir = "src/tools/imgui_bindings/";
/// The wrapper's files, `<name>.h`, `.cpp` and `.json` for each wrapped header.
const wrapper_dir = bindings_dir ++ "dear_bindings/";
const config_path = bindings_dir ++ "include/imconfig_zig.h";

/// A header of ImGui's that dear_bindings wraps, and the name its wrapper's files take.
const Wrapped = struct {
    header: []const u8,
    name: []const u8,
};

/// ImGui's public header — the bindings' root — and its internal one, which includes it and is wrapped
/// without its declarations; the generator reads them in that order.
const public: Wrapped = .{ .header = "imgui.h", .name = "dcimgui" };
const internal: Wrapped = .{ .header = "imgui_internal.h", .name = "dcimgui_internal" };
const wrapped = [_]Wrapped{ public, internal };

pub const DearImgui = struct {
    /// The generated Zig bindings, with the library linked.
    module: *std.Build.Module,
    /// ImGui and its C wrapper, for what else links against ImGui (ImGuizmo); its headers installed.
    library: *std.Build.Step.Compile,
};

/// Dear ImGui from source (`imgui`, the docking branch) with its C wrapper, and Zig bindings generated
/// from the wrapper's description by `generate.zig`, a host tool run at build time. Resolved against
/// `b`, which must be the engine's builder.
pub fn createDearImgui(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) DearImgui {
    const upstream = b.dependency("imgui", .{});
    const library = b.addLibrary(.{
        .name = "dear_imgui",
        .root_module = b.createModule(.{
            .target = target,
            // C++ in debug is slow, and ImGui's own asserts are what matter.
            .optimize = if (optimize == .debug) .safe else optimize,
            .link_libc = true,
        }),
    });
    const include = b.path(bindings_dir ++ "include");
    library.root_module.addIncludePath(upstream.path(""));
    library.root_module.addIncludePath(include);
    library.installHeadersDirectory(include, "", .{});
    library.installHeadersDirectory(upstream.path(""), "", .{});
    library.root_module.addCSourceFiles(.{
        .root = upstream.path(""),
        // The demo too: the wrapper calls it, so it must link, and an app may show it.
        .files = &.{ "imgui.cpp", "imgui_demo.cpp", "imgui_draw.cpp", "imgui_tables.cpp", "imgui_widgets.cpp" },
        .flags = flags,
    });
    for (wrapped) |header| {
        library.root_module.addCSourceFile(.{ .file = b.path(b.fmt("{s}{s}.cpp", .{ wrapper_dir, header.name })), .flags = flags });
    }

    const generator = b.addExecutable(.{
        .name = "imgui_bindings",
        .root_module = b.createModule(.{
            .root_source_file = b.path(bindings_dir ++ "generate.zig"),
            .target = b.graph.host,
            .optimize = @import("modules.zig").tool_optimize,
        }),
    });
    const generate = b.addRunArtifact(generator);
    generate.addFileArg(b.path(b.fmt("{s}{s}.json", .{ wrapper_dir, public.name })));
    const bindings = generate.addOutputFileArg("dear_imgui.zig");
    generate.addFileArg(b.path(bindings_dir ++ "templates/cimgui_prefix.zig.template"));
    generate.addFileArg(b.path(bindings_dir ++ "templates/cimgui_postfix.zig.template"));
    generate.addFileArg(b.path(b.fmt("{s}{s}.json", .{ wrapper_dir, internal.name })));
    const module = b.createModule(.{ .root_source_file = bindings, .target = target, .optimize = optimize });
    module.linkLibrary(library);
    return .{ .module = module, .library = library };
}

/// ImGuizmo — transform gizmos drawn with ImGui — plus the C shim `src/imgui/gizmo/gizmo.zig` calls.
///
/// **Compiled against `imgui_library`, with its exact flags**: ImGuizmo reads ImGui's structs
/// directly, so a different config would change their layouts with no error. Linking the ImGui
/// library brings its headers. ImGuizmo has no `build.zig`, so it is a plain source package pinned by
/// commit (MIT licence).
pub fn createImGuizmo(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    imgui_library: *std.Build.Step.Compile,
) *std.Build.Step.Compile {
    const upstream = b.dependency("imguizmo", .{});
    const library = b.addLibrary(.{
        .name = "imguizmo",
        .root_module = b.createModule(.{
            .target = target,
            // As ImGui is built: C++ in debug is slow and its own asserts are what matter.
            .optimize = if (optimize == .debug) .safe else optimize,
            .link_libc = true,
        }),
    });
    library.root_module.linkLibrary(imgui_library);
    library.root_module.addIncludePath(upstream.path("src"));
    library.root_module.addCSourceFile(.{ .file = upstream.path("src/ImGuizmo.cpp"), .flags = flags });
    library.root_module.addCSourceFile(.{ .file = b.path("src/imgui/gizmo/shim.cpp"), .flags = flags });
    return library;
}

/// What `zig build imgui-bindings` runs: dear_bindings on the pinned ImGui's headers, rewriting the
/// wrapper committed in `src/tools/imgui_bindings/dear_bindings/` — run into the cache and copied back
/// file by file, since dear_bindings also describes every header a wrapped one includes, a few
/// megabytes nothing reads. Needs a `python3` with dear_bindings' `ply` on the path. `null` until the
/// lazy `dear_bindings` dependency is fetched, which the build runner does on the next configure.
pub fn addBindingsUpdate(b: *std.Build) ?*std.Build.Step {
    const dear_bindings = b.lazyDependency("dear_bindings", .{}) orelse return null;
    const upstream = b.dependency("imgui", .{});
    const update = b.addUpdateSourceFiles();
    for (wrapped) |header| {
        const run = b.addSystemCommand(&.{"python3"});
        run.addFileArg(dear_bindings.path("dear_bindings.py"));
        run.addArg("--imconfig-path");
        run.addFileArg(b.path(config_path));
        // The internal header includes the public one, whose declarations are the public wrapper's.
        if (!std.mem.eql(u8, header.header, public.header)) {
            run.addArg("--include");
            run.addFileArg(upstream.path(public.header));
        }
        run.addArg("-o");
        // A path prefix, not a file: dear_bindings writes `<prefix>.h`, `.cpp` and `.json` beside it.
        const prefix = run.addOutputFileArg(header.name);
        run.addFileArg(upstream.path(header.header));
        // Which python and ply run it are inputs no step can see.
        run.has_side_effects = true;
        for ([_][]const u8{ ".h", ".cpp", ".json" }) |extension| {
            const name = b.fmt("{s}{s}", .{ header.name, extension });
            update.addCopyFileToSource(prefix.dirname().path(b, name), b.fmt("{s}{s}", .{ wrapper_dir, name }));
        }
    }
    return &update.step;
}
