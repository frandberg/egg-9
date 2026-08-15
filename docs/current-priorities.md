# Current Priorities

## Immediate
Create a batch renderer with that uses what we've abstracted in the graphics and rendering features. 
Make this a simple api so that sanbox app can become clean.



## Verification

- For code that affects engine runtime behavior, prefer `mise exec -- zig build` plus a short sandbox smoke test.
- For sandbox smoke tests, run the installed app directly so the interrupt targets the actual process:
  `mise exec -- zig build install && ./zig-out/bin/Sandbox & pid=$!; sleep 3; kill -INT "$pid"; wait "$pid"`.
- Do not rely on interrupting `zig build sandbox`; that can signal the build runner instead of the spawned app and leave the window open.
- Never run the sandbox without sending an interrupt within a few seconds.
- If a build fails, do to unrelated errors, do not assume the sandbox is valid, ask before refactoring other parts of the code 
  to make the build work.


## Future 
Add more engine systems and refine graphic capabilities.
Build out sandbox in accordance with the engine features and capabilities to 
test the engines capabilities.


## Avoid For Now
- Scene graph complexity in the core.
