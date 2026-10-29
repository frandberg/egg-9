# src/tools/imgui_bindings/

Dear ImGui's Zig bindings, owned: what turns ImGui's C++ into the `dear_imgui` module that
`imgui_integration` exports as `ig` (`src/imgui/CLAUDE.md`). The build compiles ImGui and runs the
generator (`build/CLAUDE.md`, Dear ImGui). Taken from `dear_imgui_zig` (Games-by-Mason, MIT; its
licence is `LICENSE` here).

- **Layout.** `dear_bindings/` is dear_bindings' output for `imgui.h` and `imgui_internal.h`: a C
  wrapper (`dcimgui*.h`, `dcimgui*.cpp`), compiled into the ImGui library, and a JSON description of
  every declaration. `generate.zig` turns the description into Zig — enums typed, flags packed structs,
  functions methods of the struct they take first — between `templates/`' prefix (the exported
  `__imgui_zig_assert` and `__imgui_zig_log` that `imconfig_zig.h` calls, and `zig.beginSilenceLogs`)
  and postfix (`col32`, a macro the description lacks). `include/imconfig_zig.h` is the config every
  ImGui source is compiled with, through `imgui_flags`.
- **The bindings are committed for one ImGui version and move with it.** dear_bindings is Python, so
  its output is committed and the build needs no Python; the generator runs at build time on the
  committed description. The wrapper and the description must match the ImGui source the build
  fetches, declaration for declaration: a wrapper from another version compiles against the wrong
  headers or calls functions that are not there.
- **Ours, not a package's**, because a new ImGui is dear_bindings run on its headers, and a package's
  copy moves when its maintainer runs it. Here ImGui moves when the engine needs it.
- **Not ImGui's C API used directly from Zig**: ImGui is C++, which Zig cannot call, so a generated C
  wrapper is needed whichever way; what this adds is typed Zig on top of it, which the engine's rules
  ask for (enum tags read as values, packed flags) and which `[*c]` pointers and integer flags lose.
- **Only ImGui itself is wrapped**: no stock backend, since the integration draws and reads input
  through the engine's own interfaces (`src/imgui/CLAUDE.md`).
- **The generator needs a value for every enum member it meets.** A version that adds one to an enum
  the generator lists fails at build time; the generator's own diagnostics name the declaration.
