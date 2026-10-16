# src/shell/

Module `shell`: the default program around an applet. `Shell(.{ .applet, .config, .window, .scene })` is an
`Application` that runs one applet alone in a window. The sandbox's whole program is one
(`sandbox/src/root.zig`).

The root `CLAUDE.md` holds the layering diagram. `src/engine/CLAUDE.md`'s `applet/` section holds the
applet interface and `Hosted`, which this is written against; `src/application/CLAUDE.md` holds the
contract it implements.

- **A module of its own, above `egg-9` and `application`.** It is the one piece that needs both the
  engine's applet interface and the runtime's application contract. It was `engine.game.Shell`, which
  made it the only engine code naming `RuntimeContext` — the engine depending on the runtime's
  contract for one file. Inside `application` it would make the runtime depend on the engine. Above
  both, the module graph keeps either from happening rather than a comment asking nobody to.
- **`Shell(desc)` is the default host: the program that runs one applet alone.** An
  `Application` owning a window and its surface, which loads the scene asset, lends it to `init`,
  feeds its `Hosted` applet every event and the window's framebuffer size, renders the applet to the
  surface and quits on the window closing or a `.quit` request. The
  sandbox's whole program is one `Shell(...)` (`sandbox/src/root.zig`).
  - **A provided default, not a requirement.** It is written against the applet's public interface
    only, so a project wanting more of a program — a menu before the applet, fullscreen, a second
    window — writes its own the same way. The editor is the second host: it instantiates and
    validates the same applet type to play the scene it is editing (`editor/CLAUDE.md`).
  - **It is not `WindowView` again.** That was plumbing *inside* an app, bundling a window with the
    renderer the app drew through, while the app itself was still the sandbox's game. A shell is
    the whole program around an applet that has no window — the part every applet writes identically.
    It passes the rule `src/engine/CLAUDE.md`'s helpers section sets: the same code in every app, and getting it wrong fails
    silently. (Forwarding resizes to the surface was its clearest instance; the runtime does that now,
    for every app.)
  - Smoke-tested through the sandbox, and by a temporary probe in the sandbox's game returning
    `.quit` after 120 frames — the program exited through the request.
