# src/coreaudio/

Module name `coreaudio_api` — the audio output on macOS, on darwin-zig's AudioToolbox, CoreAudio and
CoreAudioTypes. One concern of one file: `Output.zig` (the default output unit, started and stopped)
and its device tests in `tests/`.

- **Core Audio's default output unit, not AVAudioEngine**: the mixer is ours (`src/mixer/CLAUDE.md`),
  so all a platform adds is something that calls a render function on its audio thread. The default
  output unit is that and nothing more — a few C functions and structs — and it follows the system's
  default device as it changes, its converter adapting the rate. AVAudioEngine would bring Apple's
  mixing, an Objective-C surface with blocks and notifications, and a restart on every device change;
  AudioQueue hands buffers back tens of milliseconds late.
- **The output knows no mixer**, and the mixer no output: `Output.Render` is a context pointer and a
  function taking an interleaved `[]f32` to overwrite — a real type, never `anytype` — which whatever
  runs a program fills from `Mixer.render`. Nothing does yet.
- **The format is the caller's** (`Output.Desc`: a rate and a count of channels, always f32,
  interleaved and packed), not constants here: the mixer's `Mixer.rate` and `Mixer.channels` are the
  one answer to what it renders, which whoever wires the two passes on. The unit's input scope on bus 0
  takes it; the unit converts it to the device on its output scope. A rate the unit cannot take is
  `error.OutputFormatUnsupported` — ten million frames a second is (its test); a rate of 0 is not
  refused, since Core Audio reads it as any rate.
- **The render callback is set at `start`, not `init`**: it calls back through the `Output`'s address,
  which the value `init` returns does not have until the caller has put it somewhere. So an `Output`
  stays where it is while started.
- **A device is looked for before the unit is made** (`kAudioHardwarePropertyDefaultOutputDevice`):
  the default output component exists on a machine with no output at all, so without the question
  `error.OutputDeviceMissing` would surface as some later call's status.
- **The real-time rules**: the callback allocates nothing, locks nothing, logs nothing, calls no
  Objective-C and reaches no panic on anything Core Audio hands it — a missing list, no buffer,
  memory no `f32` can be read from, a buffer shorter than the frames asked are each written around
  (`fill`). It renders as many whole frames as the first buffer holds of those asked — one buffer,
  the format being interleaved — and silences the rest. It reads only `render` and `channels`, which
  nothing writes while the output is started.
- **`stop` returns once no callback runs**: `AudioOutputUnitStop`, called off the render thread, waits
  for the render thread to leave the callback, so whatever the render function reads may be freed
  once `stop` returns. `deinit` stops first, then uninitializes and disposes the unit. Disposing a
  running unit stops it as well, so no test tells the two apart; `stop` is kept so the wait is
  `stop`'s promise rather than a side effect of disposing.
- **A failure of the platform is `error.Unexpected`**, its status logged at `.warn` under `coreaudio`,
  as the Metal backend's are; `stop`, which returns nothing, logs its failure and goes on. Neither
  `Unexpected` nor `OutputDeviceMissing` has a test: only the machine causes them.
- **Tests: one binary, run by `zig build test-audio`** — as the Metal backend's are `test-gpu`'s —
  and compiled by `zig build test`, so a binding that moves breaks `test`. Its device tests start the
  real default output rendering silence, so nothing is heard; with no output device they print why and
  are skipped. `fill`'s own test needs no device but is in the same binary: `test` runs no binary that
  would start the output.
- **Hazard: with no device the callback stops**, and whatever it renders holds where it was; a device
  change, and what is heard, are checked by hand.
