//! nativefiledialog-extended's entry points, from `nfd.h`, declared by hand: the UTF-8 ones every
//! backend defines, and only those this module calls.

/// `nfdresult_t`.
pub const Result = enum(c_int) { err, okay, cancel };

pub extern fn NFD_Init() Result;
/// Only after an `NFD_Init` that returned `.okay`.
pub extern fn NFD_Quit() void;
/// `out_path` is the library's, freed with `NFD_FreePathU8`, when the result is `.okay`.
pub extern fn NFD_PickFolderU8(out_path: *?[*:0]u8, default_path: ?[*:0]const u8) Result;
pub extern fn NFD_FreePathU8(path: [*:0]u8) void;
/// Why the last call failed, or `null`.
pub extern fn NFD_GetError() ?[*:0]const u8;
