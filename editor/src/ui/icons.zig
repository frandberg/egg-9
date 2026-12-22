//! The editor's icons: glyphs of Lucide (`editor/fonts/Lucide.ttf`, ISC — the license beside it),
//! merged into the UI font (`imgui_integration`'s `Gui.Desc.Font.merged`), so an icon is a character in
//! any label — `icons.light ++ " Light"` — drawn, clipped and colored as text is.
//!
//! **Named for what they mean here, not for their pictures**: `sprite`, not `image`, so changing which
//! picture means a sprite is one line. The codepoints are the font's own (its `info.json`); a name
//! missing from it is a box, not a crash, and the test checks each is in the merged range.

const std = @import("std");

/// The codepoints the merged font is asked for: Lucide's, in the private-use area.
pub const first: u21 = 0xe000;
pub const last: u21 = 0xe5ff;

// What an entity is, in the Hierarchy and the inspector's headers.
pub const sprite = "\u{e0f6}";
pub const tilemap = "\u{e0e9}";
pub const text = "\u{e198}";
pub const shape = "\u{e4b3}";
pub const light = "\u{e1c2}";
pub const body = "\u{e061}";
pub const camera = "\u{e064}";
pub const mesh = "\u{e524}";
pub const source = "\u{e1ab}";
/// The scene's settings, and the environment among them.
pub const environment = "\u{e2b2}";
pub const prefab = "\u{e129}";
pub const entity = "\u{e1cb}";
pub const transform = "\u{e2e5}";
pub const animation = "\u{e3e7}";
pub const parent = "\u{e408}";
pub const tag = "\u{e2ad}";
/// A collection: named, ordered entities of the scene.
pub const collection = "\u{e106}";
/// A rig, and a bone of one.
pub const rig = "\u{e358}";
/// A rig posed to test it, and a pose kept.
pub const pose = "\u{e297}";
/// A rig at its rest.
pub const rest = "\u{e21e}";
/// Sides linked: an edit to one copied to the other.
pub const link = "\u{e102}";

// Commands.
pub const save = "\u{e14d}";
pub const revert = "\u{e145}";
pub const undo = "\u{e2a1}";
pub const redo = "\u{e2a0}";
pub const cut = "\u{e14e}";
pub const copy = "\u{e09e}";
pub const paste = "\u{e3e8}";
pub const duplicate = "\u{e2d0}";
pub const delete = "\u{e18e}";
pub const add = "\u{e13d}";
pub const unparent = "\u{e45a}";
pub const back = "\u{e048}";
pub const frame = "\u{e29e}";
pub const play = "\u{e13c}";
pub const stop = "\u{e167}";
pub const pause = "\u{e12e}";
pub const step = "\u{e3ea}";
pub const restart = "\u{e148}";
pub const move = "\u{e121}";
pub const rotate = "\u{e149}";
pub const scale = "\u{e2ec}";
pub const local = "\u{e2fe}";
pub const grid = "\u{e4ff}";
pub const snap = "\u{e2b5}";
pub const colliders = "\u{e0ac}";
pub const lighting = "\u{e178}";
pub const brush = "\u{e2e7}";
pub const palette = "\u{e09a}";
pub const layout = "\u{e529}";
pub const run = "\u{e485}";
pub const export_game = "\u{e2cc}";
pub const new_project = "\u{e0d9}";
pub const open_project = "\u{e247}";
pub const busy = "\u{e10a}";

// Panels and the rest.
pub const hierarchy = "\u{e408}";
pub const inspector = "\u{e29a}";
pub const assets = "\u{e247}";
pub const log = "\u{e181}";
pub const viewport = "\u{e291}";
pub const search = "\u{e151}";
pub const expand = "\u{e06f}";
pub const warning = "\u{e193}";
pub const scene = "\u{e110}";
/// A scene of each kind, where the kind matters: making one, and the scene open.
pub const scene_2d = scene;
pub const scene_3d = mesh;
pub const file = "\u{e0c0}";

test "every icon is one codepoint in the range the merged font is asked for" {
    inline for (comptime std.meta.declarations(@This())) |name| {
        const value = @field(@This(), name);
        if (@TypeOf(value) == *const [3:0]u8) {
            const codepoint = try std.unicode.utf8Decode(value);
            try std.testing.expect(codepoint >= first and codepoint <= last);
        }
    }
}
