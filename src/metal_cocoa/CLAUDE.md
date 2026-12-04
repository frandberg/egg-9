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
  - **It asks for the program's step rate** (`preferredFrameRateRange`), so a 60 Hz game on a 120 Hz
    display is called sixty times a second, not twice for each step; the frame runs what steps its
    time owes either way.
  - **It stops while its layer is off screen** — a window minimized or hidden — which is why the driver
    keeps a timer as well.
- Nothing here has unit tests: it needs a window and a display, which only the smoke tests have.
