const ir = @import("ir.zig");
const dep = @import("dependence.zig");

pub const Vec4f = @Vector(4, f32);
pub const Vec4i = @Vector(4, i32);

pub const MemoryState = struct {
    f_arrays: [ir.MAX_ARRAYS][ir.ARR_LEN]f32,
    i_arrays: [ir.MAX_ARRAYS][ir.ARR_LEN]i32,
};

pub fn initMemory(mem: *MemoryState, seed: u32) void {
    var s: u32 = seed ^ 0x9e3779b9;
    var a: usize = 0;
    while (a < ir.MAX_ARRAYS) : (a += 1) {
        var idx: usize = 0;
        while (idx < ir.ARR_LEN) : (idx += 1) {
            s ^= s << 13;
            s ^= s >> 17;
            s ^= s << 5;
            const signed_val: i32 = @as(i32, @bitCast(s & 0xFFFF)) - 32768;
            mem.i_arrays[a][idx] = @divTrunc(signed_val, 37);
            mem.f_arrays[a][idx] = @as(f32, @floatFromInt(mem.i_arrays[a][idx])) * 0.125;
        }
    }
}

pub fn buildVectorPlan(loop: *const ir.LoopIR) ir.VectorPlan {
    const summary = dep.analyzeLoop(loop);
    const count = loop.hi - loop.lo;
    const width: u8 = if (summary.safe_width == 4 and count >= 4) 4 else 1;
    const vec_iters = if (width == 4) @divTrunc(count, 4) * 4 else 0;

    var plan = ir.VectorPlan{
        .vector_width = width,
        .vec_lo = loop.lo,
        .vec_end = loop.lo + vec_iters,
        .epilogue_lo = loop.lo + vec_iters,
        .epilogue_hi = loop.hi,
        .min_positive_dist = summary.min_carried_dist,
        .disproved_by_gcd = summary.disproved_gcd_count > 0,
        .disproved_by_banerjee = summary.disproved_banerjee_count > 0,
        .unit_stride_all = summary.unit_stride_all,
        .vec_ops = undefined,
        .num_vec_ops = 0,
    };

    if (width == 4) {
        var k: u8 = 0;
        while (k < loop.num_ops) : (k += 1) {
            const sop = loop.ops[k];
            const vop_kind: ir.VecOpKind = switch (sop.op) {
                .load_a, .load_b => .v_load,
                .const_f => .v_splat_f,
                .const_i => .v_splat_i,
                .add_f => .v_add_f,
                .sub_f => .v_sub_f,
                .mul_f => .v_mul_f,
                .fma_f => .v_fma_f,
                .add_i => .v_add_i,
                .mul_i => .v_mul_i,
                .clamp_f => .v_clamp_f,
                .fptosi_sat => .v_trunc_sat_f2i,
                .sitofp => .v_convert_i2f,
                .store => .v_store,
            };
            plan.vec_ops[k] = .{
                .op = vop_kind,
                .dst = sop.dst,
                .src0 = sop.src0,
                .src1 = sop.src1,
                .src2 = sop.src2,
                .imm_i = sop.imm_i,
                .imm_f = sop.imm_f,
            };
        }
        plan.num_vec_ops = loop.num_ops;
    }
    return plan;
}

inline fn clampScalarF(v: f32) f32 {
    if (v < -1000.0) return -1000.0;
    if (v > 1000.0) return 1000.0;
    return v;
}

inline fn truncSatScalar(v: f32) i32 {
    if (v >= 2147483520.0) return 2147483647;
    if (v <= -2147483648.0) return -2147483648;
    return @intFromFloat(v);
}

fn execScalarRange(loop: *const ir.LoopIR, mem: *MemoryState, lo: i32, hi: i32) void {
    var f_regs: [16]f32 = @splat(0.0);
    var i_regs: [16]i32 = @splat(0);

    var idx: i32 = lo;
    while (idx < hi) : (idx += 1) {
        var k: u8 = 0;
        while (k < loop.num_ops) : (k += 1) {
            const op = loop.ops[k];
            switch (op.op) {
                .load_a, .load_b => {
                    const rf = loop.refs[op.src0];
                    const pos: usize = @intCast(rf.stride * idx + rf.offset);
                    if (rf.elem_ty == .f32_ty) {
                        f_regs[op.dst] = mem.f_arrays[rf.array_id][pos];
                    } else {
                        i_regs[op.dst] = mem.i_arrays[rf.array_id][pos];
                    }
                },
                .const_f => f_regs[op.dst] = op.imm_f,
                .const_i => i_regs[op.dst] = op.imm_i,
                .add_f => f_regs[op.dst] = f_regs[op.src0] + f_regs[op.src1],
                .sub_f => f_regs[op.dst] = f_regs[op.src0] - f_regs[op.src1],
                .mul_f => f_regs[op.dst] = f_regs[op.src0] * f_regs[op.src1],
                .fma_f => f_regs[op.dst] = f_regs[op.src0] * f_regs[op.src1] + f_regs[op.src2],
                .add_i => i_regs[op.dst] = i_regs[op.src0] +% i_regs[op.src1],
                .mul_i => i_regs[op.dst] = i_regs[op.src0] *% i_regs[op.src1],
                .clamp_f => f_regs[op.dst] = clampScalarF(f_regs[op.src0]),
                .fptosi_sat => i_regs[op.dst] = truncSatScalar(f_regs[op.src0]),
                .sitofp => f_regs[op.dst] = @floatFromInt(i_regs[op.src0]),
                .store => {
                    const rf = loop.refs[op.src0];
                    const pos: usize = @intCast(rf.stride * idx + rf.offset);
                    if (rf.elem_ty == .f32_ty) {
                        mem.f_arrays[rf.array_id][pos] = f_regs[op.src1];
                    } else {
                        mem.i_arrays[rf.array_id][pos] = i_regs[op.src1];
                    }
                },
            }
        }
    }
}

pub fn execScalar(loop: *const ir.LoopIR, mem: *MemoryState) void {
    execScalarRange(loop, mem, loop.lo, loop.hi);
}

pub fn execVectorized(loop: *const ir.LoopIR, plan: *const ir.VectorPlan, mem: *MemoryState) void {
    if (plan.vector_width != 4) {
        execScalarRange(loop, mem, loop.lo, loop.hi);
        return;
    }

    var vf_regs: [16]Vec4f = @splat(@splat(0.0));
    var vi_regs: [16]Vec4i = @splat(@splat(0));
    const lo_clamp: Vec4f = @splat(-1000.0);
    const hi_clamp: Vec4f = @splat(1000.0);
    const sat_hi: Vec4f = @splat(2147483520.0);
    const sat_lo: Vec4f = @splat(-2147483648.0);

    var idx: i32 = plan.vec_lo;
    while (idx < plan.vec_end) : (idx += 4) {
        var k: u8 = 0;
        while (k < plan.num_vec_ops) : (k += 1) {
            const vop = plan.vec_ops[k];
            switch (vop.op) {
                .v_load => {
                    const rf = loop.refs[vop.src0];
                    const pos: usize = @intCast(rf.stride * idx + rf.offset);
                    if (rf.elem_ty == .f32_ty) {
                        const ptr: *const [4]f32 = @ptrCast(&mem.f_arrays[rf.array_id][pos]);
                        vf_regs[vop.dst] = ptr.*;
                    } else {
                        const ptr: *const [4]i32 = @ptrCast(&mem.i_arrays[rf.array_id][pos]);
                        vi_regs[vop.dst] = ptr.*;
                    }
                },
                .v_splat_f => vf_regs[vop.dst] = @splat(vop.imm_f),
                .v_splat_i => vi_regs[vop.dst] = @splat(vop.imm_i),
                .v_add_f => vf_regs[vop.dst] = vf_regs[vop.src0] + vf_regs[vop.src1],
                .v_sub_f => vf_regs[vop.dst] = vf_regs[vop.src0] - vf_regs[vop.src1],
                .v_mul_f => vf_regs[vop.dst] = vf_regs[vop.src0] * vf_regs[vop.src1],
                .v_fma_f => vf_regs[vop.dst] = vf_regs[vop.src0] * vf_regs[vop.src1] + vf_regs[vop.src2],
                .v_add_i => vi_regs[vop.dst] = vi_regs[vop.src0] +% vi_regs[vop.src1],
                .v_mul_i => vi_regs[vop.dst] = vi_regs[vop.src0] *% vi_regs[vop.src1],
                .v_clamp_f => vf_regs[vop.dst] = @min(@max(vf_regs[vop.src0], lo_clamp), hi_clamp),
                .v_trunc_sat_f2i => {
                    const clamped = @min(@max(vf_regs[vop.src0], sat_lo), sat_hi);
                    vi_regs[vop.dst] = @intFromFloat(clamped);
                },
                .v_convert_i2f => vf_regs[vop.dst] = @floatFromInt(vi_regs[vop.src0]),
                .v_store => {
                    const rf = loop.refs[vop.src0];
                    const pos: usize = @intCast(rf.stride * idx + rf.offset);
                    if (rf.elem_ty == .f32_ty) {
                        const ptr: *[4]f32 = @ptrCast(&mem.f_arrays[rf.array_id][pos]);
                        ptr.* = vf_regs[vop.src1];
                    } else {
                        const ptr: *[4]i32 = @ptrCast(&mem.i_arrays[rf.array_id][pos]);
                        ptr.* = vi_regs[vop.src1];
                    }
                },
            }
        }
    }

    // Scalar epilogue for remainder iterations
    if (plan.epilogue_lo < plan.epilogue_hi) {
        execScalarRange(loop, mem, plan.epilogue_lo, plan.epilogue_hi);
    }
}
