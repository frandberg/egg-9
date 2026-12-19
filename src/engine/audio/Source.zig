//! The audio source component: a sound an entity plays from where it is. Both kinds of scene hold it —
//! a 2D entity is heard at its x and y, a 3D one at its position — and it has no position of its own: its
//! voice is placed by its entity's world placement (`placeAt`). Consumed by the audio system
//! (`SourceSet`), which a live world plays it through.

const std = @import("std");
const asset = @import("asset");
const math = @import("math");
const core = @import("core");

const Voice = core.Audio.Voice;

const Source = @This();

/// The sound it plays.
sound: asset.SoundHandle,
/// A gain, 0 silent and 1 the sound as it is (`Voice.Desc.volume`).
volume: f32 = 1,
/// A rate, 2 an octave up (`Voice.Desc.pitch`).
pitch: f32 = 1,
/// From its last frame back to its first until stopped; otherwise it ends after its last.
looping: bool = false,
/// Played as its entity is spawned; otherwise when the app asks (`SourceSet.play`).
autoplay: bool = true,
/// How it is heard by its distance from the listener.
spatial: Voice.Spatial = .{},

/// What `check` refuses: a value the mixer would refuse to play.
pub const CheckError = error{
    /// A volume below 0, past `Voice.max_volume`, or not a number.
    SourceVolumeOutOfRange,
    /// A pitch outside `Voice.min_pitch` to `Voice.max_pitch`.
    SourcePitchOutOfRange,
    /// A spatial range whose `min_distance` is not greater than zero, or whose `max_distance` is less
    /// than it or not finite.
    SourceSpatialRangeInvalid,
};

/// Whether the mixer would play this source as it says: what a scene's load holds every source to, so a
/// value no voice takes is refused with the scene that holds it rather than when its entity spawns.
pub fn check(self: Source) CheckError!void {
    if (!(self.volume >= 0 and self.volume <= Voice.max_volume)) return error.SourceVolumeOutOfRange;
    if (!(self.pitch >= Voice.min_pitch and self.pitch <= Voice.max_pitch)) return error.SourcePitchOutOfRange;
    const spatial = self.spatial;
    if (!(spatial.min_distance > 0 and spatial.max_distance >= spatial.min_distance and std.math.isFinite(spatial.max_distance))) return error.SourceSpatialRangeInvalid;
}

/// The voice this source plays from its entity: `sound`, the mixer's sound its asset was made into, at
/// `position` — its entity's place in the world, a 2D entity's x and y at z 0, since a 2D position's z
/// is its draw depth — or heard unplaced where its entity has no place in the world (`null`, the screen
/// layer's). Into the bus of the `Audio` it is played through.
pub fn placeAt(self: Source, sound: core.Audio.Sound.Handle, position: ?math.Vec3f) Voice.Desc {
    return .{
        .sound = sound,
        .volume = self.volume,
        .pitch = self.pitch,
        .looping = self.looping,
        .placement = if (position) |at| .{ .at = at } else .none,
        .spatial = self.spatial,
    };
}

/// What playing this loads, appended to `handles`: its sound (`scene2d.findAssets`, `scene3d.findAssets`).
pub fn listAssets(self: Source, allocator: std.mem.Allocator, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    try handles.append(allocator, .{ .sound = self.sound });
}

test "a source is refused each value the mixer would refuse, by name, and passes at each bound" {
    const sound: asset.SoundHandle = .fromInt(0x00000000_0000_4000_8000_000000000001);
    try (Source{ .sound = sound, .volume = 0, .pitch = Voice.min_pitch }).check();
    try (Source{ .sound = sound, .volume = Voice.max_volume, .pitch = Voice.max_pitch, .spatial = .{ .min_distance = 0.5, .max_distance = 0.5 } }).check();
    const refused = [_]struct { Source, CheckError }{
        .{ .{ .sound = sound, .volume = -0.01 }, error.SourceVolumeOutOfRange },
        .{ .{ .sound = sound, .volume = Voice.max_volume * 1.01 }, error.SourceVolumeOutOfRange },
        .{ .{ .sound = sound, .volume = std.math.nan(f32) }, error.SourceVolumeOutOfRange },
        .{ .{ .sound = sound, .pitch = Voice.min_pitch * 0.99 }, error.SourcePitchOutOfRange },
        .{ .{ .sound = sound, .pitch = Voice.max_pitch * 1.01 }, error.SourcePitchOutOfRange },
        .{ .{ .sound = sound, .spatial = .{ .min_distance = 0 } }, error.SourceSpatialRangeInvalid },
        .{ .{ .sound = sound, .spatial = .{ .min_distance = 2, .max_distance = 1 } }, error.SourceSpatialRangeInvalid },
        .{ .{ .sound = sound, .spatial = .{ .max_distance = std.math.inf(f32) } }, error.SourceSpatialRangeInvalid },
    };
    for (refused) |case| try std.testing.expectError(case[1], case[0].check());
}

test "a source's voice is its sound at its entity's place, as loud, as high and as heard by distance as it says" {
    const source: Source = .{ .sound = .fromInt(0x00000000_0000_4000_8000_000000000001), .volume = 0.5, .pitch = 2, .looping = true, .spatial = .{ .min_distance = 2, .max_distance = 30, .rolloff = .linear } };
    const sound: core.Audio.Sound.Handle = .{ .value = 7 };
    const placed = source.placeAt(sound, .{ .x = 1, .y = 2, .z = 3 });
    try std.testing.expectEqual(sound, placed.sound);
    try std.testing.expectEqual(@as(?core.Audio.Bus.Handle, null), placed.bus);
    try std.testing.expectEqual(0.5, placed.volume);
    try std.testing.expectEqual(2, placed.pitch);
    try std.testing.expect(placed.looping);
    try std.testing.expectEqual(math.Vec3f{ .x = 1, .y = 2, .z = 3 }, placed.placement.at);
    try std.testing.expectEqual(source.spatial, placed.spatial);
    // With no place, heard as it is.
    try std.testing.expectEqual(Voice.Placement.none, source.placeAt(sound, null).placement);
}
