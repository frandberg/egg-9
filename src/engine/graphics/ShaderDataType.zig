pub const Type = enum {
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

    unorm8,
    unorm8x2,
    unorm8x3,
    unorm8x4,
    snorm8,
    snorm8x2,
    snorm8x3,
    snorm8x4,

    unorm16,
    unorm16x2,
    unorm16x3,
    unorm16x4,
    snorm16,
    snorm16x2,
    snorm16x3,
    snorm16x4,
    pub fn byteSize(data_type: Type) u32 {
        return switch (data_type) {
            .float, .int, .uint => 4,
            .float2, .int2, .uint2 => 8,
            .float3, .int3, .uint3 => 12,
            .float4, .int4, .uint4 => 16,

            .mat2 => 2 * byteSize(.float2),
            .mat3 => 3 * byteSize(.float3),
            .mat4 => 4 * byteSize(.float4),

            .unorm8, .snorm8 => 1,
            .unorm8x2, .snorm8x2 => 2,
            .unorm8x3, .snorm8x3 => 3,
            .unorm8x4, .snorm8x4 => 4,

            .unorm16, .snorm16 => 2,
            .unorm16x2, .snorm16x2 => 4,
            .unorm16x3, .snorm16x3 => 6,
            .unorm16x4, .snorm16x4 => 8,
        };
    }

    pub fn vertexAttributeLocationCount(data_type: Type) u32 {
        return switch (data_type) {
            .mat2 => 2,
            .mat3 => 3,
            .mat4 => 4,
            else => 1,
        };
    }

    pub fn matrixColumnDataType(data_type: Type) ?Type {
        return switch (data_type) {
            .mat2 => .float2,
            .mat3 => .float3,
            .mat4 => .float4,
            else => null,
        };
    }
};
