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
  ImGui source is compiled with, through `build/internal/imgui.zig`'s `flags`.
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
- **`zig build imgui-bindings` regenerates `dear_bindings/`** from the pinned ImGui's headers with
  the pinned dear_bindings (a lazy dependency, so nothing else fetches it), run into the cache and
  copied back file by file: dear_bindings also describes every header a wrapped one includes, a few
  megabytes nothing reads, which are left behind. It needs a `python3` with `ply==3.11` on the path —
  a throwaway venv does: `python3 -m venv <dir> && <dir>/bin/pip install ply==3.11`, then
  `PATH="<dir>/bin:$PATH" zig build imgui-bindings`.
- **Moving ImGui to a new version**, in order:
  1. Repin `imgui` in `build.zig.zon` (the docking branch's tag, `v<version>-docking`), and
     `dear_bindings` to a release that knows the new headers.
  2. `zig build imgui-bindings`, and read the diff of `dear_bindings/`.
  3. `zig build`: the generator may need a new enum member or type (below), and the integration and
     the editor whatever ImGui changed in its API.
  4. Compare `Gui.defaultFontConfig` with the new `ImFontConfig` constructor (`src/imgui/CLAUDE.md`).
  5. Every test step, `test-golden` included — ImGui's drawing moves between versions, so its
     references are regenerated (`EGG9_UPDATE_GOLDEN=1`) and looked at — and the editor run and
     looked at: its own drawing and ImGuizmo's handles. ImGuizmo may need moving too
     (`build/CLAUDE.md`).
- **The generator decides what dear_bindings leaves to the C preprocessor, by name** — each part of
  a new version that it does not know fails the build, naming it:
  - **A preprocessor conditional** is decided true or false in `skip`, as the build compiles ImGui
    (`build/internal/imgui.zig`'s `flags`, Zig's clang): a new one panics with its expression.
  - **A define whose value is no Zig expression** — a C++ attribute, an alias of a function-like
    macro — is listed in `isUnbindableDefine`; every other define is written as a constant.
  - **A private helper keeps its underscore where a public method has its name**
    (`ImDrawList::_AddLine` is `_addLine` beside `addLine`): the generator drops a leading underscore,
    and two methods of one name do not compile.
  - **A struct dear_bindings lists twice in one header** (a forward declaration repeated) is written
    once.
  - **An enum needs a value for every member it meets**: a member added to an enum the generator
    lists fails the build, named.
