# src/cocoa/

Module `cocoa_api`: macOS's own window system behind `core.WindowSystem.Context`, on AppKit through
darwin-zig's bindings (`src/metal/CLAUDE.md`), the window system a program built for
macOS on Metal runs on unless its build says `-Dwindow-system=glfw`. Made for a macOS target alone. The interface's rules are
`src/core/CLAUDE.md`'s; this file holds what is Cocoa's.

- **Layout**: `Backend.zig` (the window system: its windows, events, cursor and clipboard), `Window.zig`
  (one window — AppKit's, its view, which takes the input, and its delegate), `keys.zig` (a key's code,
  the modifiers and which characters are text, as the engine names them) and `application.zig` (the
  application and its run loop).
- **The run loop calls the program** (`application.run`): `NSApplication` run until stopped, calling
  back once it has launched, on a timer in the common modes, and when it is asked to quit. Not a loop
  of the program's own asking AppKit for events, as GLFW's is: AppKit runs loops of its own — a
  window resized, a menu tracked, a modal panel — inside which such a loop stops, and UIKit has no
  other way at all. The runtime's driver is what the callbacks reach
  (`src/runtime/platform/window_system/cocoa.zig`).
- **Events are queued as AppKit delivers them, and polled** (`pollEvents`), so the runtime's frame takes
  them as it takes GLFW's.
- **The view is a class of its own** (`Egg9View`, `objc.defineClass`), the window's first responder:
  - **Text comes from the input method** (`NSTextInputClient`, `interpretKeyEvents:`), so dead keys and
    compositions give the character they make. No text is marked: a composition in progress is the
    input method's own to show.
  - **A key released with Command held reaches the view through a monitor** (`Backend.key_up_monitor`):
    AppKit sends a view none.
  - **No method that needs its superclass's is overridden** — darwin-zig's classes have no call to
    `super`. The tracking area covers the visible rect by itself (`in_visible_rect`), so
    `updateTrackingAreas` is left alone, and a resize is heard by the delegate, not `setFrameSize:`.
- **Closing is the program's to decide**: a window's close button and the application's Quit
  (`applicationShouldTerminate:`, canceled) are each `window_quit`, which the runtime acts on as the app
  declared (`Declaration.on_close`). A window goes only when it is destroyed.
- **The cursor**: `[NSCursor hide]` counts, so the backend hides it once and shows it once
  (`setCursorHidden`). Captured, it is hidden, held at the view's center (`CGWarpMouseCursorPosition`,
  `CGAssociateMouseAndMouseCursorPosition`) while the window is the key one, and its position moved by
  each event's motion — what GLFW's disabled cursor does.
- **A trackpad's precise scroll is scaled by a tenth**, as GLFW scales it, so it reads as a wheel's notches.
- **Cocoa presents through Metal alone**: a window's surface and the display link that calls its frames
  are `metal_cocoa_integration`'s (`src/metal_cocoa/CLAUDE.md`), and `App.create` refuses Cocoa with
  Vulkan.
- **The backend logs under `cocoa`.**
- **Tests**: what needs no window — the key codes, the modifiers, which characters are text
  (`keys.zig`). The rest needs a window and a person, which only the smoke tests have.
