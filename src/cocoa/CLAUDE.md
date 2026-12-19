# src/cocoa/

Module `cocoa_api`: macOS's own window system behind `core.WindowSystem.Context`, on AppKit through
darwin-zig's bindings (`src/metal/CLAUDE.md`), the window system every program built for macOS runs
on. Made for a macOS target alone. The interface's rules are
`src/core/CLAUDE.md`'s; this file holds what is Cocoa's.

- **Layout**: `Backend.zig` (the window system: its windows, events, cursor and clipboard), `Window.zig`
  (one window — AppKit's, its view, which takes the input, and its delegate), `Gamepads.zig` (the pads,
  through GameController), `keys.zig` (a key's code, the modifiers and which characters are text, as
  the engine names them) and `application.zig` (the application and its run loop).
- **The run loop calls the program** (`application.run`): `NSApplication` run until stopped, calling
  back once it has launched, on a timer in the common modes, and when it is asked to quit. Not a loop
  of the program's own asking AppKit for events: AppKit runs loops of its own — a
  window resized, a menu tracked, a modal panel — inside which such a loop stops, and UIKit has no
  other way at all. The runtime's driver is what the callbacks reach
  (`src/runtime/platform/window_system/cocoa.zig`).
- **Events are queued as AppKit delivers them, and polled** (`pollEvents`), so the runtime's frame takes
  them at its start, as `core.WindowSystem` hands any window system's.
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
  each event's motion, unbounded by the screen's edges.
- **Gamepads come from Apple's GameController framework** (`Gamepads.zig`), not IOKit's HID: the
  framework maps every family it knows onto the standard layout by place, honors the user's remapping
  in System Settings and the system's own use of the home button, and speaks to a pad's motors and
  lights, where HID would need a mapping database and each vendor's reports. A pad with no extended
  profile (a remote) is left out. **Its calls come on the main queue**, which AppKit's run loop
  drains, so a pad's events join the backend's queue in order with the keys' and nothing is locked.
  **Each change reads the pad's whole state** and reports what differs from the last
  (`core.Input.Gamepad.findChanges`), rather than a handler per element: one place maps the framework's
  elements, and a tap between frames is still seen. **A pad's record outlives its going** until the
  backend's end, since a change the framework queued before the disconnection may still be called
  with it. Watched from the first window, the backend's address fixed by then; only while the program
  is in front (`shouldMonitorBackgroundEvents` left off), as keys are.
  - **Rumble is CoreHaptics' engines the framework makes for a pad**, one in each grip where it has
    them — the low motor the left, the high the right — else one for the whole pad at the stronger of
    the two, made the first time it rumbles. Each rumble is a continuous event of the asked strength
    and length, played in place of the last; the engine is started before each, since one the system
    stopped — the program sent behind, the haptics server restarted — starts again, and starting one
    that runs does nothing.
- **A trackpad's precise scroll is scaled by a tenth**, so it reads as a wheel's notches.
- **Cocoa presents through Metal alone**: a window's surface and the display link that calls its frames
  are `metal_cocoa_integration`'s (`src/metal_cocoa/CLAUDE.md`).
- **The backend logs under `cocoa`.**
- **Tests**: what needs no window — the key codes, the modifiers, which characters are text
  (`keys.zig`), a pad's family from its product category (`Gamepads.zig`). The rest needs a window and
  a person, which only the smoke tests have — and a pad, by hand: connected and gone while running,
  every button and stick, quiet in the background.
