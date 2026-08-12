const ShaderData = @import("ShaderData.zig");

pub const DataType = enum {
    float,
    float2,
    float3,
    float4,

    int,
    int2,
    int3,
    int4,

    uint,
    uint2,
    uint3,
    uint4,

    mat2,
    mat3,
    mat4,
};

pub const Range = struct {
    offset: u32 = 0,
    size: u32,
    visibility: ShaderData.Visibility,
};
