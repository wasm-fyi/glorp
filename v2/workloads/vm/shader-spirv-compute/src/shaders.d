module shaders;

import spirv_types;

@nogc nothrow:

// Shader 1: Workgroup Parallel Scan + Shared-Memory Reduction
// Uses subgroup exclusive prefix fadd, shared memory store/load, ControlBarrier, and global prefix update.
immutable SpvInst[24] SHADER_WG_SCAN = [
    SpvInst(SpvOp.OpLoadBuiltin, 0, 0, 0, 0, 0, 0, 0.0f),   // i0 = local_id (0..15)
    SpvInst(SpvOp.OpLoadBuiltin, 1, 0, 0, 0, 0, 2, 0.0f),   // i1 = global_id
    SpvInst(SpvOp.OpLoadBuiltin, 2, 0, 0, 0, 0, 3, 0.0f),   // i2 = lane_id (0..3)
    SpvInst(SpvOp.OpLoadSSBO,    0, 1, 0, 0, 0, 0, 0.0f),   // f0 = ssbo0[global_id]
    SpvInst(SpvOp.OpGroupNonUniformPrefixFAdd, 1, 0, 0, 0, 0, 0, 0.0f), // f1 = excl_prefix(f0)
    SpvInst(SpvOp.OpGroupNonUniformFAdd,       2, 0, 0, 0, 0, 0, 0.0f), // f2 = subgroup_sum(f0)
    SpvInst(SpvOp.OpIShr,        3, 0, 0, 0, 0, 2, 0.0f),   // i3 = subgroup_id (local_id >> 2)
    SpvInst(SpvOp.OpStoreShared, 0, 3, 2, 0, 0, 64, 0.0f),  // shared[64 + subgroup_id] = subgroup_sum
    SpvInst(SpvOp.OpControlBarrier),                         // --- Workgroup Barrier ---
    SpvInst(SpvOp.OpLoadShared,  3, 2, 0, 0, 0, 64, 0.0f),  // f3 = shared[64 + lane_id] (all 4 sg sums!)
    SpvInst(SpvOp.OpGroupNonUniformPrefixFAdd, 4, 3, 0, 0, 0, 0, 0.0f), // f4 = prefix of sg sums
    SpvInst(SpvOp.OpStoreShared, 0, 2, 4, 0, 0, 80, 0.0f),  // shared[80 + lane_id] = sg_offset
    SpvInst(SpvOp.OpControlBarrier),                         // --- Workgroup Barrier ---
    SpvInst(SpvOp.OpLoadShared,  5, 3, 0, 0, 0, 80, 0.0f),  // f5 = shared[80 + subgroup_id]
    SpvInst(SpvOp.OpFAdd,        6, 1, 5, 0, 0, 0, 0.0f),   // f6 = excl_prefix + sg_offset
    SpvInst(SpvOp.OpFAdd,        7, 6, 0, 0, 0, 0, 0.0f),   // f7 = inclusive scan!
    SpvInst(SpvOp.OpStoreSSBO,   0, 1, 7, 0, 2, 0, 0.0f),   // ssbo_out[global_id] = inclusive scan
    SpvInst(SpvOp.OpReturn),
    SpvInst(SpvOp.OpNop), SpvInst(SpvOp.OpNop), SpvInst(SpvOp.OpNop),
    SpvInst(SpvOp.OpNop), SpvInst(SpvOp.OpNop), SpvInst(SpvOp.OpNop),
];

// Shader 2: 1D/Tile Stencil + Halo Shared-Memory Blur & Luminance Mix
// Loads neighborhood into shared_mem, syncs with ControlBarrier, evaluates dot4 + mix + clamp.
immutable SpvInst[30] SHADER_TILE_FILTER = [
    SpvInst(SpvOp.OpLoadBuiltin, 0, 0, 0, 0, 0, 0, 0.0f),   // i0 = local_id
    SpvInst(SpvOp.OpLoadBuiltin, 1, 0, 0, 0, 0, 2, 0.0f),   // i1 = global_id
    SpvInst(SpvOp.OpConstantI,   2, 0, 0, 0, 0, 1, 0.0f),   // i2 = 1
    SpvInst(SpvOp.OpConstantI,   3, 0, 0, 0, 0, 4, 0.0f),   // i3 = 4
    SpvInst(SpvOp.OpIAdd,        4, 0, 2, 0, 0, 0, 0.0f),   // i4 = local_id + 1 (halo offset)
    SpvInst(SpvOp.OpLoadSSBO,    0, 1, 0, 0, 0, 0, 0.0f),   // f0 = ssbo0[global_id]
    SpvInst(SpvOp.OpLoadSSBO,    1, 1, 0, 0, 1, 0, 0.0f),   // f1 = ssbo1[global_id]
    SpvInst(SpvOp.OpStoreShared, 0, 4, 0, 0, 0, 0, 0.0f),   // shared[local_id + 1] = f0
    SpvInst(SpvOp.OpStoreShared, 0, 4, 1, 0, 0, 32, 0.0f),  // shared[32 + local_id + 1] = f1
    SpvInst(SpvOp.OpControlBarrier),                         // --- Workgroup Barrier ---
    SpvInst(SpvOp.OpLoadShared,  2, 0, 0, 0, 0, 0, 0.0f),   // f2 = left neighbor shared[local_id]
    SpvInst(SpvOp.OpLoadShared,  3, 0, 0, 0, 0, 2, 0.0f),   // f3 = right neighbor shared[local_id + 2]
    SpvInst(SpvOp.OpConstantF,   4, 0, 0, 0, 0, 0, 0.25f),  // f4 = 0.25
    SpvInst(SpvOp.OpConstantF,   5, 0, 0, 0, 0, 0, 0.50f),  // f5 = 0.50
    SpvInst(SpvOp.OpFMul,        6, 2, 4, 0, 0, 0, 0.0f),   // f6 = 0.25 * left
    SpvInst(SpvOp.OpFMul,        7, 3, 4, 0, 0, 0, 0.0f),   // f7 = 0.25 * right
    SpvInst(SpvOp.OpFMul,        8, 0, 5, 0, 0, 0, 0.0f),   // f8 = 0.50 * center
    SpvInst(SpvOp.OpFAdd,        9, 6, 7, 0, 0, 0, 0.0f),
    SpvInst(SpvOp.OpFAdd,       10, 9, 8, 0, 0, 0, 0.0f),   // f10 = blurred sample
    SpvInst(SpvOp.OpConstantF,  11, 0, 0, 0, 0, 0, 0.35f),  // f11 = mix factor
    SpvInst(SpvOp.OpFMix,       12, 10, 1, 11, 0, 0, 0.0f), // f12 = mix(blurred, ssbo1, 0.35)
    SpvInst(SpvOp.OpConstantF,  13, 0, 0, 0, 0, 0, 0.0f),   // f13 = 0.0
    SpvInst(SpvOp.OpConstantF,  14, 0, 0, 0, 0, 0, 4.0f),   // f14 = 4.0
    SpvInst(SpvOp.OpFClamp,     15, 12, 13, 14, 0, 0, 0.0f),
    SpvInst(SpvOp.OpStoreSSBO,   0, 1, 15, 0, 2, 256, 0.0f), // ssbo_out[256 + global_id]
    SpvInst(SpvOp.OpReturn),
    SpvInst(SpvOp.OpNop), SpvInst(SpvOp.OpNop), SpvInst(SpvOp.OpNop), SpvInst(SpvOp.OpNop),
];

// Shader 3: 4-wide SoA vec4 Dot-Product Lighting & Specular BRDF Shader
// Computes dot(N, L), dot(N, H), divergent predication (NdotL > 0), sqrt attenuation, mix, and clamp.
immutable SpvInst[36] SHADER_BRDF_DOT = [
    SpvInst(SpvOp.OpLoadBuiltin, 1, 0, 0, 0, 0, 2, 0.0f),   // i1 = global_id
    SpvInst(SpvOp.OpConstantI,   2, 0, 0, 0, 0, 4, 0.0f),   // i2 = 4
    SpvInst(SpvOp.OpIMul,        3, 1, 2, 0, 0, 0, 0.0f),   // i3 = global_id * 4 (vec4 stride)
    // Load Normal vec4 into f0..f3 from ssbo0
    SpvInst(SpvOp.OpLoadSSBO,    0, 3, 0, 0, 0, 0, 0.0f),
    SpvInst(SpvOp.OpLoadSSBO,    1, 3, 0, 0, 0, 1, 0.0f),
    SpvInst(SpvOp.OpLoadSSBO,    2, 3, 0, 0, 0, 2, 0.0f),
    SpvInst(SpvOp.OpLoadSSBO,    3, 3, 0, 0, 0, 3, 0.0f),
    // Load Light vec4 into f4..f7 from ssbo1
    SpvInst(SpvOp.OpLoadSSBO,    4, 3, 0, 0, 1, 0, 0.0f),
    SpvInst(SpvOp.OpLoadSSBO,    5, 3, 0, 0, 1, 1, 0.0f),
    SpvInst(SpvOp.OpLoadSSBO,    6, 3, 0, 0, 1, 2, 0.0f),
    SpvInst(SpvOp.OpLoadSSBO,    7, 3, 0, 0, 1, 3, 0.0f),
    // Normalize-like length via OpDot4(N, N) and OpFSqrt
    SpvInst(SpvOp.OpDot4,        8, 0, 0, 0, 0, 0, 0.0f),   // f8 = dot(N, N)
    SpvInst(SpvOp.OpConstantF,   9, 0, 0, 0, 0, 0, 0.001f),
    SpvInst(SpvOp.OpFAdd,        8, 8, 9, 0, 0, 0, 0.0f),
    SpvInst(SpvOp.OpFSqrt,       8, 8, 0, 0, 0, 0, 0.0f),   // f8 = |N|
    // Compute NdotL = dot(N, L) / |N|
    SpvInst(SpvOp.OpDot4,       10, 0, 4, 0, 0, 0, 0.0f),
    SpvInst(SpvOp.OpFDiv,       10, 10, 8, 0, 0, 0, 0.0f),
    // Predicated branchless select: if NdotL > 0.0 ? NdotL : 0.0
    SpvInst(SpvOp.OpConstantF,  11, 0, 0, 0, 0, 0, 0.0f),
    SpvInst(SpvOp.OpConstantF,  12, 0, 0, 0, 0, 0, 1.0f),
    SpvInst(SpvOp.OpFOrdGreaterThan, 0, 10, 11, 0, 0, 0, 0.0f), // pred[0] = NdotL > 0
    SpvInst(SpvOp.OpSelect,     13, 10, 11, 0, 0, 0, 0.0f),  // f13 = max(NdotL, 0)
    SpvInst(SpvOp.OpFClamp,     13, 13, 11, 12, 0, 0, 0.0f), // f13 = clamp(NdotL, 0, 1)
    // Specular term: pow2(f13) * fresnel
    SpvInst(SpvOp.OpFMul,       14, 13, 13, 0, 0, 0, 0.0f),
    SpvInst(SpvOp.OpConstantF,  15, 0, 0, 0, 0, 0, 0.15f),  // ambient
    SpvInst(SpvOp.OpConstantF,  16, 0, 0, 0, 0, 0, 0.95f),  // lit peak
    SpvInst(SpvOp.OpFMix,       17, 15, 16, 13, 0, 0, 0.0f), // diffuse mix
    SpvInst(SpvOp.OpFAdd,       18, 17, 14, 0, 0, 0, 0.0f),  // shaded + spec
    // Subgroup average luminance check
    SpvInst(SpvOp.OpGroupNonUniformFAdd, 19, 18, 0, 0, 0, 0, 0.0f),
    SpvInst(SpvOp.OpConstantF,  20, 0, 0, 0, 0, 0, 0.25f),
    SpvInst(SpvOp.OpFMul,       21, 19, 20, 0, 0, 0, 0.0f),  // subgroup avg
    SpvInst(SpvOp.OpFMix,       22, 18, 21, 20, 0, 0, 0.0f), // subtle subgroup GI blend
    SpvInst(SpvOp.OpStoreSSBO,   0, 1, 22, 0, 2, 512, 0.0f), // ssbo_out[512 + global_id]
    SpvInst(SpvOp.OpReturn),
    SpvInst(SpvOp.OpNop), SpvInst(SpvOp.OpNop), SpvInst(SpvOp.OpNop),
];
