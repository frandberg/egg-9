//! Asset identity: uuids and the kind-typed handles built from them.
//!
//! Apart from `format/kind.zig` because `Uuid` comes from `utils`, a named import `format/` may not
//! have.

const std = @import("std");
const utils = @import("utils");

const format = @import("format/format.zig");

const Kind = format.Kind;

/// An asset's identity with no kind baked in — what `registry.json` stores, and what a `Handle` is
/// built from once the kind is known. The file format speaks only this, because the kind lives in
/// `MetaData`'s active tag and storing it twice could disagree.
pub const Uuid = utils.Uuid(.asset);

/// Kind-typed handles, for *use* sites: a texture handle cannot be passed where a shader handle is
/// expected, which is what makes `asset_names.test_texture` safe to hand to `Assets.texture`.
///
/// They buy type safety at call sites and **not** validation. Nothing checks that a given uuid
/// really belongs to an asset of that kind — `fromUuid` and `Uuid.fromInt` both just reinterpret —
/// so a generated constant built from the wrong entry would type-check and then miss at lookup.
/// The manifest's kind-tagged key is what turns that into a miss rather than a wrong hit.
pub const TextureHandle = utils.Uuid(.texture_asset);
pub const ShaderHandle = utils.Uuid(.shader_asset);
pub const AtlasHandle = utils.Uuid(.atlas_asset);
pub const SceneHandle = utils.Uuid(.scene_asset);
pub const TilemapHandle = utils.Uuid(.tilemap_asset);
pub const PrefabHandle = utils.Uuid(.prefab_asset);
pub const FontHandle = utils.Uuid(.font_asset);
pub const AnimatorHandle = utils.Uuid(.animator_asset);
pub const MeshHandle = utils.Uuid(.mesh_asset);
pub const CollisionMeshHandle = utils.Uuid(.collision_mesh_asset);
pub const SoundHandle = utils.Uuid(.sound_asset);
pub const RigHandle = utils.Uuid(.rig_asset);
pub const RigClipHandle = utils.Uuid(.rig_clip_asset);

/// An authored entity's identity in a scene file, and how authored data refers to an entity — in
/// memory and on disk. Not an asset, but the scene format's own vocabulary, as `Uuid` is the
/// registry's: here rather than in `engine.scene` so what reads a scene file without the engine — the
/// generated entity names, which import only this module — can name it.
pub const EntityUuid = utils.Uuid(.entity);

/// An entity of a prefab file, as what is outside the file names it: the uuid the file keys it by
/// (an `EntityUuid` there, `as` this), typed apart because no scene holds an entity under it — each
/// instance's entity made from it has a uuid of its own, derived from the instance's and this one.
pub const PrefabEntityUuid = utils.Uuid(.prefab_entity);

/// An entity of a prefab: the prefab, and the entity's uuid within it. What the generated
/// `asset_names.<prefab>_entities` names, and what an instance's entity is found by.
pub const PrefabEntity = struct {
    prefab: PrefabHandle,
    uuid: PrefabEntityUuid,
};

/// A bool parameter of an animator: the animator, and the parameter's place in it. What the
/// generated `asset_names.<animator>_parameters` names, typed by the parameter's kind, so a float is
/// never set on it; the animator it carries is checked when it is set
/// (`engine.animation.AnimatorSet.setBool`).
pub const BoolParameter = struct {
    animator: AnimatorHandle,
    index: u8,
};

/// A float parameter of an animator, as `BoolParameter` is a bool one.
pub const FloatParameter = struct {
    animator: AnimatorHandle,
    index: u8,
};

/// A trigger of an animator — a one-shot, spent by the transition that reads it — as `BoolParameter`
/// is a bool parameter.
pub const Trigger = struct {
    animator: AnimatorHandle,
    index: u8,
};

/// A bone of a rig: the rig, and the bone's place in its `bones`. What the generated
/// `asset_names.<rig>_bones` names, so a game finds a bone — where a hand is — without a name or a
/// search; the rig it carries is checked where it is used.
pub const RigBone = struct {
    rig: RigHandle,
    index: u16,
};

/// A slot of a rig, its place in its `slots`, as `RigBone` is a bone: what `<rig>_slots` names.
pub const RigSlot = struct {
    rig: RigHandle,
    index: u16,
};

/// An attachment of a rig — a part — its place in its `attachments`, as `RigBone` is a bone: what
/// `<rig>_attachments` names.
pub const RigAttachment = struct {
    rig: RigHandle,
    index: u16,
};

/// A constraint of a rig, its place in its `constraints`, as `RigBone` is a bone: what
/// `<rig>_constraints` names, so a game sets an ik constraint's target without a name or a search.
pub const RigConstraint = struct {
    rig: RigHandle,
    index: u16,
};

/// A mask of a rig, its place in its `masks`, as `RigBone` is a bone: what `<rig>_masks` names, so a
/// game limits a clip layer to a mask's bones without a name or a search.
pub const RigMask = struct {
    rig: RigHandle,
    index: u16,
};

/// An event of a rig clip: the clip, and the event's place among its names, each once in the order
/// they first appear (`RigClip.listEventNames`). What the generated `asset_names.<clip>_events` names,
/// so a game tells which event playback passed without comparing text.
pub const RigEvent = struct {
    clip: RigClipHandle,
    index: u16,
};

/// Any asset's handle, its kind the active tag — how the manifest keys its entries, so a lookup of the
/// wrong kind misses.
pub const Handle = union(Kind) {
    texture: TextureHandle,
    shader: ShaderHandle,
    atlas: AtlasHandle,
    scene: SceneHandle,
    tilemap: TilemapHandle,
    prefab: PrefabHandle,
    font: FontHandle,
    animator: AnimatorHandle,
    mesh: MeshHandle,
    collision_mesh: CollisionMeshHandle,
    sound: SoundHandle,
    rig: RigHandle,
    rig_clip: RigClipHandle,

    pub fn fromUuid(asset_kind: Kind, asset_uuid: Uuid) Handle {
        return switch (asset_kind) {
            .texture => .{ .texture = .{ .value = asset_uuid.value } },
            .shader => .{ .shader = .{ .value = asset_uuid.value } },
            .atlas => .{ .atlas = .{ .value = asset_uuid.value } },
            .scene => .{ .scene = .{ .value = asset_uuid.value } },
            .tilemap => .{ .tilemap = .{ .value = asset_uuid.value } },
            .prefab => .{ .prefab = .{ .value = asset_uuid.value } },
            .font => .{ .font = .{ .value = asset_uuid.value } },
            .animator => .{ .animator = .{ .value = asset_uuid.value } },
            .mesh => .{ .mesh = .{ .value = asset_uuid.value } },
            .collision_mesh => .{ .collision_mesh = .{ .value = asset_uuid.value } },
            .sound => .{ .sound = .{ .value = asset_uuid.value } },
            .rig => .{ .rig = .{ .value = asset_uuid.value } },
            .rig_clip => .{ .rig_clip = .{ .value = asset_uuid.value } },
        };
    }

    pub fn uuid(self: Handle) Uuid {
        return switch (self) {
            inline else => |handle| .{ .value = handle.value },
        };
    }

    pub fn kind(self: Handle) Kind {
        return std.meta.activeTag(self);
    }
};
