module spirv_types;

import core.simd;

@nogc nothrow:

enum uint SUBGROUP_WIDTH = 4;
enum uint SUBGROUPS_PER_WG = 4;
enum uint WG_INVOCATIONS = SUBGROUP_WIDTH * SUBGROUPS_PER_WG; // 16 invocations per workgroup
enum uint NUM_WORKGROUPS = 8;
enum uint MAX_SSA_REGS = 48;
enum uint SHARED_MEM_SIZE = 256; // float4 entries (1024 floats = 4KB workgroup shared)
enum uint SSBO_SIZE = 512;       // float4 entries

enum SpvOp : ubyte {
    OpNop = 0,
    OpConstantF = 1,
    OpConstantI = 2,
    OpLoadBuiltin = 3,      // dst, builtin_id (0=local_idx, 1=wg_id, 2=global_idx, 3=subgroup_lane)
    OpFAdd = 4,
    OpFSub = 5,
    OpFMul = 6,
    OpFDiv = 7,
    OpFNegate = 8,
    OpDot4 = 9,             // dst = dot(src0[0..3], src1[0..3]) across 4 lanes
    OpFMix = 10,            // dst = mix(src0, src1, src2)
    OpFClamp = 11,          // dst = clamp(src0, src1, src2)
    OpFSqrt = 12,
    OpFMax = 13,
    OpFMin = 14,
    OpFOrdGreaterThan = 15, // sets predicate mask reg
    OpFOrdLessThan = 16,
    OpSelect = 17,          // dst = select(pred_reg, src0, src1)
    OpGroupNonUniformFAdd = 18, // dst = horizontal subgroup sum across 4 lanes
    OpGroupNonUniformPrefixFAdd = 19, // exclusive prefix sum across 4 lanes
    OpLoadShared = 20,      // dst = shared[imm_base + int_reg[src0]]
    OpStoreShared = 21,     // shared[imm_base + int_reg[src0]] = src1 (masked by exec)
    OpLoadSSBO = 22,        // dst = ssbo[buf_id][imm_base + int_reg[src0]]
    OpStoreSSBO = 23,       // ssbo[buf_id][imm_base + int_reg[src0]] = src1
    OpIAdd = 24,
    OpIMul = 25,
    OpIShr = 26,
    OpIShl = 27,
    OpIAnd = 28,
    OpControlBarrier = 29,  // workgroup barrier
    OpBranchIfLoop = 30,    // if int_reg[src0] < imm: jump target
    OpReturn = 31,
}

struct SpvInst {
    SpvOp op;
    ubyte dst;
    ubyte src0;
    ubyte src1;
    ubyte src2;
    ubyte aux;
    short imm;
    float fimm;
}

struct SubgroupState {
    float4[MAX_SSA_REGS] freg;
    int4[MAX_SSA_REGS]   ireg;
    int4[16]             pred;
    int4                 exec_mask;
    uint                 pc;
    uint                 subgroup_id;
    uint                 wg_id;
    bool                 at_barrier;
    bool                 finished;
}

struct WorkgroupState {
    SubgroupState[SUBGROUPS_PER_WG] subgroups;
    align(16) float[SHARED_MEM_SIZE * 4] shared_mem; // indexed by invocation or float4
    uint barrier_arrived;
}

struct SpirvVM {
    WorkgroupState wg;
    align(16) float[SSBO_SIZE * 4] ssbo0;
    align(16) float[SSBO_SIZE * 4] ssbo1;
    align(16) float[SSBO_SIZE * 4] ssbo_out;
    uint total_insts;
    uint total_barriers;
}
