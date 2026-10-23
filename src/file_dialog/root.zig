//! The platform's own file dialogs — `NSOpenPanel` on macOS, the shell's dialog on Windows, the XDG
//! desktop portal's on Linux — through nativefiledialog-extended, which this module links
//! (`build/internal/modules.zig`). A folder picker so far.
//!
//! **Modal: call it between frames.** `pickFolder` returns once the person has chosen or cancelled,
//! and the platform runs its own event loop meanwhile, so an app with a frame loop calls it from its
//! update, never while a frame is being built or recorded.

/// The platform's folder picker: the folder chosen, or `null` when cancelled.
pub const pickFolder = @import("folder.zig").pickFolder;
