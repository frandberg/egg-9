# Current Priorities

## Immediate
  - Implement graphics/rendering resource and functionality so that a triangle can be rendered without hacks or workarounds
  - Make these new features into a nice api with Graphics and Renderer



## Verification

- For code that affects engine runtime behavior, prefer both `zig build` and `zig build sandbox`.
- Treat `zig build sandbox` as the default smoke test for startup, frame loop, presentation, and clean shutdown.
- Use the sandbox signal-based shutdown path to end runtime verification cleanly; do not rely on closing the window to stop the test app.

## Near Term

  - Build a test renderer using the new graphics and rendering features.


## Avoid For Now

- Scene graph complexity in the core.
- Premature cross-backend abstractions.
