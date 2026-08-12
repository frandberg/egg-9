# Current Priorities

## Immediate
- Implement graphics pipelines in a solid and expandable way that integrates with the rest of the vulkan backend
  and create the add it to the api agnsotic interface.



## Verification

- For code that affects engine runtime behavior, prefer `zig build` plus a short sandbox smoke test.
- For sandbox smoke tests, run the installed app directly so the interrupt targets the actual process:
  `zig build install && ./zig-out/bin/Sandbox & pid=$!; sleep 3; kill -INT "$pid"; wait "$pid"`.
- Do not rely on interrupting `zig build sandbox`; that can signal the build runner instead of the spawned app and leave the window open.
- Never run the sandbox without sending an interrupt within a few seconds.


## Future 
  - Build and ECS so that we can build higher level systems that operate on Scenes.
  - Build a test renderer using the new graphics and rendering features and the ECS.



## Avoid For Now

- Scene graph complexity in the core.
- Do not touch or consider `src/engine/batch_renderer` for now; it is not ready and sandbox is not using it.
