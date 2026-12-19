module subgroup_simd;

import core.simd;
import ldc.simd;
import spirv_types;

@nogc nothrow:

extern(C) void spirv_rt_mix4(const(float)* a, const(float)* b, const(float)* t, float* out_);
extern(C) void spirv_rt_clamp4(const(float)* x, float lo, float hi, float* out_);

pragma(inline, true)
float4 splat4(float v) {
    float4 r = v;
    return r;
}

pragma(inline, true)
int4 splat_i4(int v) {
    int4 r = v;
    return r;
}

// Compute 4-lane horizontal subgroup sum of `v` replicated into all 4 lanes via shufflevector
pragma(inline, true)
float4 subgroup_reduce_fadd(float4 v) {
    float4 s1 = shufflevector!(float4, 1, 0, 3, 2)(v, v);
    float4 sum1 = v + s1;
    float4 s2 = shufflevector!(float4, 2, 3, 0, 1)(sum1, sum1);
    return sum1 + s2;
}

// Compute exclusive prefix sum across 4 subgroup lanes: [0, v0, v0+v1, v0+v1+v2]
pragma(inline, true)
float4 subgroup_exclusive_prefix_fadd(float4 v) {
    float4 zero = splat4(0.0f);
    // shift right by 1 lane: [0, v0, v1, v2]
    float4 sh1 = shufflevector!(float4, 4, 0, 1, 2)(v, zero);
    float4 acc1 = v + sh1;
    // shift right by 2 lanes: [0, 0, v0, v0+v1]
    float4 sh2 = shufflevector!(float4, 4, 5, 0, 1)(acc1, zero);
    // exclusive prefix = sh1 + [0, 0, v0, v0+v1]? Let's compute directly:
    // lane0 = 0
    // lane1 = v0
    // lane2 = v0 + v1 = sh1[2] + sh1[1]? Wait: acc1 = [v0, v0+v1, v1+v2, v2+v3]
    // shufflevector(acc1, zero): [0, 0, acc1[0], acc1[1]] = [0, 0, v0, v0+v1]!
    // Wait: we want exclusive: [0, v0, v0+v1, v0+v1+v2]
    // inclusive = acc1 + sh2 = [v0, v0+v1, v0+v1+v2, v0+v1+v2+v3]
    float4 incl = acc1 + sh2;
    return shufflevector!(float4, 4, 0, 1, 2)(incl, zero);
}

// Clamp negative inputs to zero then compute deterministic f32x4 sqrt
pragma(inline, true)
float4 safe_sqrt4(float4 v) {
    float4 zero = splat4(0.0f);
    float4 clamped = max4(v, zero);
    // Built-in vector sqrt lowers directly to f32x4.sqrt in Wasm simd128
    float4 r;
    r[0] = clamped[0] > 0.0f ? ldc_sqrt_f32(clamped[0]) : 0.0f;
    r[1] = clamped[1] > 0.0f ? ldc_sqrt_f32(clamped[1]) : 0.0f;
    r[2] = clamped[2] > 0.0f ? ldc_sqrt_f32(clamped[2]) : 0.0f;
    r[3] = clamped[3] > 0.0f ? ldc_sqrt_f32(clamped[3]) : 0.0f;
    return r;
}

private float ldc_sqrt_f32(float x) {
    import ldc.intrinsics : llvm_sqrt;
    return llvm_sqrt(x);
}

pragma(inline, true)
float4 min4(float4 a, float4 b) {
    int4 mask = lessThan(a, b);
    return select4(mask, a, b);
}

pragma(inline, true)
float4 max4(float4 a, float4 b) {
    int4 mask = greaterThan(a, b);
    return select4(mask, a, b);
}

pragma(inline, true)
int4 greaterThan(float4 a, float4 b) {
    int4 r;
    r[0] = (a[0] > b[0]) ? -1 : 0;
    r[1] = (a[1] > b[1]) ? -1 : 0;
    r[2] = (a[2] > b[2]) ? -1 : 0;
    r[3] = (a[3] > b[3]) ? -1 : 0;
    return r;
}

pragma(inline, true)
int4 lessThan(float4 a, float4 b) {
    int4 r;
    r[0] = (a[0] < b[0]) ? -1 : 0;
    r[1] = (a[1] < b[1]) ? -1 : 0;
    r[2] = (a[2] < b[2]) ? -1 : 0;
    r[3] = (a[3] < b[3]) ? -1 : 0;
    return r;
}

pragma(inline, true)
float4 select4(int4 mask, float4 tval, float4 fval) {
    uint4 m = cast(uint4)mask;
    uint4 a = cast(uint4)tval;
    uint4 b = cast(uint4)fval;
    return cast(float4)((a & m) | (b & ~m));
}

// Execute a single SPIR-V SSA instruction on a 4-lane lockstep subgroup.
// Returns true if subgroup should pause (at ControlBarrier or Return).
bool exec_subgroup_step(SpirvVM* vm, SubgroupState* sg, const(SpvInst)* prog, uint prog_len) {
    if (sg.pc >= prog_len) {
        sg.finished = true;
        return true;
    }
    const(SpvInst)* inst = &prog[sg.pc];
    vm.total_insts += 1;

    switch (inst.op) {
    case SpvOp.OpNop:
        sg.pc += 1;
        break;
    case SpvOp.OpConstantF:
        sg.freg[inst.dst] = splat4(inst.fimm);
        sg.pc += 1;
        break;
    case SpvOp.OpConstantI:
        sg.ireg[inst.dst] = splat_i4(cast(int)inst.imm);
        sg.pc += 1;
        break;
    case SpvOp.OpLoadBuiltin: {
        int4 lanes = [0, 1, 2, 3];
        if (inst.imm == 0) {
            // LocalInvocationId.x = subgroup_id * 4 + lane
            sg.ireg[inst.dst] = splat_i4(cast(int)(sg.subgroup_id * 4)) + lanes;
        } else if (inst.imm == 1) {
            // WorkgroupId.x
            sg.ireg[inst.dst] = splat_i4(cast(int)sg.wg_id);
        } else if (inst.imm == 2) {
            // GlobalInvocationId.x = wg_id * 16 + subgroup_id * 4 + lane
            sg.ireg[inst.dst] = splat_i4(cast(int)(sg.wg_id * WG_INVOCATIONS + sg.subgroup_id * 4)) + lanes;
        } else {
            // SubgroupInvocationId
            sg.ireg[inst.dst] = lanes;
        }
        sg.pc += 1;
        break;
    }
    case SpvOp.OpFAdd:
        sg.freg[inst.dst] = sg.freg[inst.src0] + sg.freg[inst.src1];
        sg.pc += 1;
        break;
    case SpvOp.OpFSub:
        sg.freg[inst.dst] = sg.freg[inst.src0] - sg.freg[inst.src1];
        sg.pc += 1;
        break;
    case SpvOp.OpFMul:
        sg.freg[inst.dst] = sg.freg[inst.src0] * sg.freg[inst.src1];
        sg.pc += 1;
        break;
    case SpvOp.OpFDiv:
        sg.freg[inst.dst] = sg.freg[inst.src0] / sg.freg[inst.src1];
        sg.pc += 1;
        break;
    case SpvOp.OpFNegate:
        sg.freg[inst.dst] = -sg.freg[inst.src0];
        sg.pc += 1;
        break;
    case SpvOp.OpDot4: {
        // SoA vec4 dot product across 4 invocations: src0..src0+3 dot src1..src1+3
        float4 d = sg.freg[inst.src0 + 0] * sg.freg[inst.src1 + 0]
                 + sg.freg[inst.src0 + 1] * sg.freg[inst.src1 + 1]
                 + sg.freg[inst.src0 + 2] * sg.freg[inst.src1 + 2]
                 + sg.freg[inst.src0 + 3] * sg.freg[inst.src1 + 3];
        sg.freg[inst.dst] = d;
        sg.pc += 1;
        break;
    }
    case SpvOp.OpFMix: {
        align(16) float[4] a = void;
        align(16) float[4] b = void;
        align(16) float[4] t = void;
        align(16) float[4] o = void;
        storeUnaligned!float4(sg.freg[inst.src0], a.ptr);
        storeUnaligned!float4(sg.freg[inst.src1], b.ptr);
        storeUnaligned!float4(sg.freg[inst.src2], t.ptr);
        spirv_rt_mix4(a.ptr, b.ptr, t.ptr, o.ptr);
        sg.freg[inst.dst] = loadUnaligned!float4(o.ptr);
        sg.pc += 1;
        break;
    }
    case SpvOp.OpFClamp: {
        float4 x = sg.freg[inst.src0];
        float4 lo = sg.freg[inst.src1];
        float4 hi = sg.freg[inst.src2];
        sg.freg[inst.dst] = min4(max4(x, lo), hi);
        sg.pc += 1;
        break;
    }
    case SpvOp.OpFSqrt:
        sg.freg[inst.dst] = safe_sqrt4(sg.freg[inst.src0]);
        sg.pc += 1;
        break;
    case SpvOp.OpFMax:
        sg.freg[inst.dst] = max4(sg.freg[inst.src0], sg.freg[inst.src1]);
        sg.pc += 1;
        break;
    case SpvOp.OpFMin:
        sg.freg[inst.dst] = min4(sg.freg[inst.src0], sg.freg[inst.src1]);
        sg.pc += 1;
        break;
    case SpvOp.OpFOrdGreaterThan:
        sg.pred[inst.dst & 15] = greaterThan(sg.freg[inst.src0], sg.freg[inst.src1]);
        sg.pc += 1;
        break;
    case SpvOp.OpFOrdLessThan:
        sg.pred[inst.dst & 15] = lessThan(sg.freg[inst.src0], sg.freg[inst.src1]);
        sg.pc += 1;
        break;
    case SpvOp.OpSelect:
        sg.freg[inst.dst] = select4(sg.pred[inst.aux & 15], sg.freg[inst.src0], sg.freg[inst.src1]);
        sg.pc += 1;
        break;
    case SpvOp.OpGroupNonUniformFAdd:
        sg.freg[inst.dst] = subgroup_reduce_fadd(sg.freg[inst.src0]);
        sg.pc += 1;
        break;
    case SpvOp.OpGroupNonUniformPrefixFAdd:
        sg.freg[inst.dst] = subgroup_exclusive_prefix_fadd(sg.freg[inst.src0]);
        sg.pc += 1;
        break;
    case SpvOp.OpLoadShared: {
        int4 idxs = sg.ireg[inst.src0];
        float4 res;
        uint mask = (SHARED_MEM_SIZE * 4) - 1;
        for (uint l = 0; l < 4; l++) {
            uint idx = cast(uint)(idxs[l] + inst.imm) & mask;
            res[l] = vm.wg.shared_mem[idx];
        }
        sg.freg[inst.dst] = res;
        sg.pc += 1;
        break;
    }
    case SpvOp.OpStoreShared: {
        int4 idxs = sg.ireg[inst.src0];
        float4 vals = sg.freg[inst.src1];
        uint mask = (SHARED_MEM_SIZE * 4) - 1;
        for (uint l = 0; l < 4; l++) {
            if (sg.exec_mask[l] != 0) {
                uint idx = cast(uint)(idxs[l] + inst.imm) & mask;
                vm.wg.shared_mem[idx] = vals[l];
            }
        }
        sg.pc += 1;
        break;
    }
    case SpvOp.OpLoadSSBO: {
        int4 idxs = sg.ireg[inst.src0];
        float4 res;
        uint mask = (SSBO_SIZE * 4) - 1;
        const(float)* buf = (inst.aux == 0) ? vm.ssbo0.ptr : ((inst.aux == 1) ? vm.ssbo1.ptr : vm.ssbo_out.ptr);
        for (uint l = 0; l < 4; l++) {
            uint idx = cast(uint)(idxs[l] + inst.imm) & mask;
            res[l] = buf[idx];
        }
        sg.freg[inst.dst] = res;
        sg.pc += 1;
        break;
    }
    case SpvOp.OpStoreSSBO: {
        int4 idxs = sg.ireg[inst.src0];
        float4 vals = sg.freg[inst.src1];
        uint mask = (SSBO_SIZE * 4) - 1;
        float* buf = (inst.aux == 0) ? vm.ssbo0.ptr : ((inst.aux == 1) ? vm.ssbo1.ptr : vm.ssbo_out.ptr);
        for (uint l = 0; l < 4; l++) {
            if (sg.exec_mask[l] != 0) {
                uint idx = cast(uint)(idxs[l] + inst.imm) & mask;
                buf[idx] = vals[l];
            }
        }
        sg.pc += 1;
        break;
    }
    case SpvOp.OpIAdd:
        sg.ireg[inst.dst] = sg.ireg[inst.src0] + sg.ireg[inst.src1];
        sg.pc += 1;
        break;
    case SpvOp.OpIMul:
        sg.ireg[inst.dst] = sg.ireg[inst.src0] * sg.ireg[inst.src1];
        sg.pc += 1;
        break;
    case SpvOp.OpIShr:
        sg.ireg[inst.dst] = sg.ireg[inst.src0] >> cast(uint)inst.imm;
        sg.pc += 1;
        break;
    case SpvOp.OpIShl:
        sg.ireg[inst.dst] = sg.ireg[inst.src0] << cast(uint)inst.imm;
        sg.pc += 1;
        break;
    case SpvOp.OpIAnd:
        sg.ireg[inst.dst] = sg.ireg[inst.src0] & sg.ireg[inst.src1];
        sg.pc += 1;
        break;
    case SpvOp.OpControlBarrier:
        sg.pc += 1;
        sg.at_barrier = true;
        vm.wg.barrier_arrived += 1;
        vm.total_barriers += 1;
        return true;
    case SpvOp.OpBranchIfLoop:
        if (sg.ireg[inst.src0][0] < inst.imm) {
            sg.pc = cast(uint)inst.aux;
        } else {
            sg.pc += 1;
        }
        break;
    case SpvOp.OpReturn:
        sg.finished = true;
        return true;
    default:
        sg.finished = true;
        return true;
    }
    return false;
}
