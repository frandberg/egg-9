# src/file_dialog/

Module `file_dialog`: the platform's own file dialogs, through nativefiledialog-extended (nfd), which
the module links. A folder picker so far (`pickFolder`). The editor is what uses it — Open project,
and the folders of New project and Export (`editor/CLAUDE.md`); how the library is built for each
platform, and the hazard that comes with Linux, is `build/CLAUDE.md`.

- **Its own module, the C library inside it**, as `imgui_integration` holds ImGuizmo: built in
  `build/internal/modules.zig` and linked into the module, so an app importing `file_dialog` links nfd
  with nothing more, and nothing outside this directory names nfd. Files: `root.zig` the facade,
  `folder.zig` the picker, `nfd.zig` the C entry points.
- **nfd's entry points are declared by hand** (`nfd.zig`), not translated from `nfd.h`: five
  functions and a result enum, the UTF-8 ones every backend defines as real symbols. Translating the
  header would bring its every platform's typedefs for these five.
- **The platform's own dialog, not one drawn with ImGui**: a person knows their platform's, with its
  places, its recent folders and its search. **nativefiledialog-extended**, maintained, with the
  modern dialogs on each platform:
  - **On Linux the XDG desktop portal over D-Bus, not its GTK backend**: the portal is what every
    desktop answers — GNOME's, KDE's — and needs `dbus-1` alone, where GTK would bring GTK, GDK, ATK
    and GLib for one dialog.
  - Not tinyfiledialogs: it drives AppleScript on macOS and `zenity` or `kdialog` on Linux, a dialog of
    another app with the focus jumping to it.
  - Not the Zig bindings `nfd-zig`: they wrap the original nativefiledialog, which is no longer
    maintained, and use GTK on Linux; what they would save is `nfd.zig`.
- **Modal, so a caller calls it between frames.** `pickFolder` returns once the person has answered,
  and the platform spins its own event loop meanwhile: called while a frame is being built or
  recorded, that loop would run with the frame half made. The editor asks for a pick from its UI and
  runs it at the top of its next update.
- **No tests**: a dialog waits for a person, and what is left — five calls — is the library's. Every
  build of the editor and of its tests compiles and links it.
