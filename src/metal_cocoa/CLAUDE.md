# src/metal_cocoa/

Module `metal_cocoa_integration`: Metal presenting through Cocoa — where the two meet, as
`src/metal_glfw/` is for GLFW. Made for a macOS target alone, on darwin-zig's bindings.

- **A window's surface is a `CAMetalLayer` made the layer of its view** (`attachLayer`), as on GLFW.
- **Its frames come from a display link** (`DisplayLink`, a `CAMetalDisplayLink`): called on the main
  run loop, in the common modes, as the display is ready for the layer's next frame, with the drawable
  that frame draws into. The Metal backend takes drawables it is handed for such a surface rather than
  asking the layer (`Backend.handDrawable`), and the runtime's Cocoa driver runs the program's frame
  from the callback (`src/runtime/platform/window_system/cocoa.zig`).
  - **Not `CADisplayLink`**: a `CAMetalDisplayLink` hands over the drawable with the call, timed for the
    display, so a frame never waits in `nextDrawable` for one. It ties Cocoa's frames to Metal, which is
    the only GPU backend Cocoa presents through.
  - **It runs at the display's own rate**, no range asked for: a frame is drawn between steps at the
    fraction of a step it is past the last (`src/runtime/CLAUDE.md`), so a 60 Hz game on a 120 Hz
    display is drawn twice a step, each frame where it is shown.
  - **It says how long until its frame is shown** (`Callback.ready`'s `shown_in`): the update's
    `targetPresentationTimestamp` less Core Animation's clock now, so a caller adds it to a clock of
    its own — Core Animation's need not be the program's `Io`'s.
  - **It stops while its layer is off screen** — a window minimized or hidden — which is why the driver
    keeps a timer as well.
- Nothing here has unit tests: it needs a window and a display, which only the smoke tests have.
