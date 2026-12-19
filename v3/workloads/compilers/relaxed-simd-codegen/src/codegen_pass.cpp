#include "loop_ir.hpp"
#include <string.h>
#include <wasm_simd128.h>

namespace rsimd {

static void add_s(LoopKernel &k, ScalarOp op, uint8_t buf, uint16_t l = 0, uint16_t r = 0, uint16_t aux = 0) {
    uint16_t id = (uint16_t)k.scalar_count;
    k.scalar[k.scalar_count++] = ScalarInsn{id, op, buf, l, r, aux, false};
}

void build_loop_kernels(LoopKernel *out_kernels, uint32_t &out_count) {
    out_count = 0;

    // Kernel 0: FMA stencil chain out[i] = (a[i] * b[i] + c[i]) and second FMA stage
    {
        LoopKernel k{};
        k.tag = 0xFA01;
        k.trip_count = 256;
        k.lane_width = 4;
        add_s(k, S_LOAD_F32, 0); // 0: a
        add_s(k, S_LOAD_F32, 1); // 1: b
        add_s(k, S_LOAD_F32, 2); // 2: c
        add_s(k, S_FMUL, 0, 0, 1); // 3: a * b
        add_s(k, S_FADD, 0, 3, 2); // 4: (a * b) + c  -> FMA!
        add_s(k, S_FMUL, 0, 4, 1); // 5: tmp * b
        add_s(k, S_FADD, 0, 5, 0); // 6: (tmp * b) + a -> FMA!
        add_s(k, S_STORE_F32, 3, 6);
        out_kernels[out_count++] = k;
    }

    // Kernel 1: Branchless conditional select + clamped float-to-int trunc
    {
        LoopKernel k{};
        k.tag = 0x5E12;
        k.trip_count = 256;
        k.lane_width = 4;
        add_s(k, S_LOAD_F32, 0);     // 0: f_a
        add_s(k, S_LOAD_F32, 1);     // 1: f_b
        add_s(k, S_LOAD_F32, 2);     // 2: f_c
        add_s(k, S_FMUL, 0, 0, 1);   // 3: a * b
        add_s(k, S_FADD, 0, 3, 2);   // 4: a*b + c -> relaxed_madd
        add_s(k, S_F2I_SAT, 0, 4);   // 5: trunc(a*b + c) -> relaxed_trunc_f32x4
        add_s(k, S_LOAD_I32, 0);     // 6: i_a
        add_s(k, S_LOAD_I32, 1);     // 7: i_b
        add_s(k, S_CMP_GT_I32, 0, 6, 7); // 8: i_a > i_b
        add_s(k, S_SELECT_I32, 0, 5, 6, 8); // 9: mask ? trunc : i_a -> relaxed_laneselect
        add_s(k, S_STORE_I32, 3, 9);
        out_kernels[out_count++] = k;
    }

    // Kernel 2: Quantized int8 x int7 dot-product accumulation (4x4 -> i32x4)
    {
        LoopKernel k{};
        k.tag = 0xD073;
        k.trip_count = 256; // 256 i32 lanes = 1024 i8/i7 elements (64 16-byte chunks)
        k.lane_width = 4;
        add_s(k, S_LOAD_I32, 0);     // 0: acc i_a[i]
        add_s(k, S_LOAD_I8, 0);      // 1: b_a[4*i..4*i+3]
        add_s(k, S_LOAD_I8, 1);      // 2: b_b[4*i..4*i+3]
        add_s(k, S_DOT4_I8_I7_ADD, 0, 1, 2, 0); // 3: dot(b_a, b_b) + acc -> relaxed_dot_i8x16_i7x16_add
        add_s(k, S_STORE_I32, 3, 3);
        out_kernels[out_count++] = k;
    }

    // Kernel 3: Combined FMA + Trunc + LaneSelect pipeline
    {
        LoopKernel k{};
        k.tag = 0xC0B4;
        k.trip_count = 256;
        k.lane_width = 4;
        add_s(k, S_LOAD_F32, 0);     // 0: a
        add_s(k, S_LOAD_F32, 1);     // 1: b
        add_s(k, S_LOAD_F32, 2);     // 2: c
        add_s(k, S_FMUL, 0, 0, 1);   // 3
        add_s(k, S_FADD, 0, 3, 2);   // 4: relaxed_madd
        add_s(k, S_F2I_SAT, 0, 4);   // 5: relaxed_trunc
        add_s(k, S_LOAD_I32, 0);     // 6: i_a
        add_s(k, S_LOAD_I32, 1);     // 7: i_b
        add_s(k, S_CMP_GT_I32, 0, 5, 6); // 8: trunc > i_a
        add_s(k, S_SELECT_I32, 0, 5, 7, 8); // 9: mask ? trunc : i_b
        add_s(k, S_STORE_I32, 3, 9);
        out_kernels[out_count++] = k;
    }
}

void auto_vectorize_kernel(LoopKernel &k) {
    uint8_t reg_map[64];
    uint16_t use_count[64];
    memset(reg_map, 0, sizeof(reg_map));
    memset(use_count, 0, sizeof(use_count));

    for (uint32_t i = 0; i < k.scalar_count; i++) {
        const ScalarInsn &s = k.scalar[i];
        if (s.op == S_FMUL || s.op == S_FADD || s.op == S_FSUB || s.op == S_CMP_GT_I32 || s.op == S_DOT4_I8_I7_ADD) {
            use_count[s.lhs]++;
            use_count[s.rhs]++;
            if (s.op == S_DOT4_I8_I7_ADD) use_count[s.aux]++;
        } else if (s.op == S_SELECT_I32) {
            use_count[s.lhs]++;
            use_count[s.rhs]++;
            use_count[s.aux]++;
        } else if (s.op == S_F2I_SAT || s.op == S_STORE_F32 || s.op == S_STORE_I32) {
            use_count[s.lhs]++;
        }
    }

    // Pattern-match fusion pass: mark single-use FMUL feeding FADD as dead & fuse into V_RELAXED_MADD
    uint8_t next_reg = 0;
    k.vec_count = 0;

    for (uint32_t i = 0; i < k.scalar_count; i++) {
        ScalarInsn &s = k.scalar[i];
        if (s.op == S_FADD && k.scalar[s.lhs].op == S_FMUL && use_count[s.lhs] == 1) {
            k.scalar[s.lhs].dead = true;
        }
    }

    for (uint32_t i = 0; i < k.scalar_count; i++) {
        const ScalarInsn &s = k.scalar[i];
        if (s.dead) continue;

        uint8_t r = next_reg++;
        reg_map[i] = r;

        switch (s.op) {
            case S_LOAD_F32:
                k.vec[k.vec_count++] = VecInsn{V_LOAD_128, r, 0, 0, 0, s.buf_idx};
                break;
            case S_LOAD_I32:
                k.vec[k.vec_count++] = VecInsn{V_LOAD_128, r, 0, 0, 0, (uint8_t)(s.buf_idx + 20)};
                break;
            case S_LOAD_I8:
                k.vec[k.vec_count++] = VecInsn{V_LOAD_128, r, 0, 0, 0, (uint8_t)(s.buf_idx + 10)};
                break;
            case S_FMUL:
                k.vec[k.vec_count++] = VecInsn{V_FMUL_F32, r, reg_map[s.lhs], reg_map[s.rhs], 0, 0};
                break;
            case S_FADD:
                if (k.scalar[s.lhs].op == S_FMUL && k.scalar[s.lhs].dead) {
                    const ScalarInsn &mul = k.scalar[s.lhs];
                    k.vec[k.vec_count++] = VecInsn{V_RELAXED_MADD_F32, r, reg_map[mul.lhs], reg_map[mul.rhs], reg_map[s.rhs], 0};
                    k.fma_fused++;
                } else {
                    k.vec[k.vec_count++] = VecInsn{V_FADD_F32, r, reg_map[s.lhs], reg_map[s.rhs], 0, 0};
                }
                break;
            case S_FSUB:
                k.vec[k.vec_count++] = VecInsn{V_FSUB_F32, r, reg_map[s.lhs], reg_map[s.rhs], 0, 0};
                break;
            case S_CMP_GT_I32:
                k.vec[k.vec_count++] = VecInsn{V_CMP_GT_I32, r, reg_map[s.lhs], reg_map[s.rhs], 0, 0};
                break;
            case S_SELECT_I32:
                k.vec[k.vec_count++] = VecInsn{V_RELAXED_LANESELECT_I32, r, reg_map[s.lhs], reg_map[s.rhs], reg_map[s.aux], 0};
                k.select_lowered++;
                break;
            case S_F2I_SAT:
                k.vec[k.vec_count++] = VecInsn{V_RELAXED_TRUNC_F32_S, r, reg_map[s.lhs], 0, 0, 0};
                k.trunc_lowered++;
                break;
            case S_DOT4_I8_I7_ADD:
                k.vec[k.vec_count++] = VecInsn{V_RELAXED_DOT_I8_I7_ADD, r, reg_map[s.lhs], reg_map[s.rhs], reg_map[s.aux], 0};
                k.dot_lowered++;
                break;
            case S_STORE_F32:
                k.vec[k.vec_count++] = VecInsn{V_STORE_128, 0, reg_map[s.lhs], 0, 0, s.buf_idx};
                break;
            case S_STORE_I32:
                k.vec[k.vec_count++] = VecInsn{V_STORE_128, 0, reg_map[s.lhs], 0, 0, (uint8_t)(s.buf_idx + 20)};
                break;
        }
    }
    k.vec[k.vec_count++] = VecInsn{V_END, 0, 0, 0, 0, 0};
}

uint32_t emit_wasm_relaxed_bytes(const LoopKernel &k, uint8_t *out, uint32_t cap) {
    uint32_t pos = 0;
    auto push = [&](uint8_t b) {
        if (pos < cap) out[pos++] = b;
    };
    auto push_u32 = [&](uint32_t v) {
        do {
            uint8_t b = (uint8_t)(v & 0x7fu);
            v >>= 7;
            if (v) b |= 0x80u;
            push(b);
        } while (v);
    };

    for (uint32_t i = 0; i < k.vec_count; i++) {
        const VecInsn &vi = k.vec[i];
        switch (vi.op) {
            case V_LOAD_128:
                push(0x20); push(vi.buf_idx);
                push(0xfd); push_u32(0x00); push(0x04); push(0x00); // v128.load
                push(0x21); push(vi.dst_reg);
                break;
            case V_RELAXED_MADD_F32:
                push(0x20); push(vi.src0);
                push(0x20); push(vi.src1);
                push(0x20); push(vi.src2);
                push(0xfd); push_u32(0x105); // f32x4.relaxed_madd
                push(0x21); push(vi.dst_reg);
                break;
            case V_RELAXED_NMADD_F32:
                push(0x20); push(vi.src0);
                push(0x20); push(vi.src1);
                push(0x20); push(vi.src2);
                push(0xfd); push_u32(0x106); // f32x4.relaxed_nmadd
                push(0x21); push(vi.dst_reg);
                break;
            case V_RELAXED_LANESELECT_I32:
                push(0x20); push(vi.src0);
                push(0x20); push(vi.src1);
                push(0x20); push(vi.src2);
                push(0xfd); push_u32(0x109); // i32x4.relaxed_laneselect
                push(0x21); push(vi.dst_reg);
                break;
            case V_RELAXED_TRUNC_F32_S:
                push(0x20); push(vi.src0);
                push(0xfd); push_u32(0x101); // i32x4.relaxed_trunc_f32x4_s
                push(0x21); push(vi.dst_reg);
                break;
            case V_RELAXED_DOT_I8_I7_ADD:
                push(0x20); push(vi.src0);
                push(0x20); push(vi.src1);
                push(0x20); push(vi.src2);
                push(0xfd); push_u32(0x112); // i32x4.relaxed_dot_i8x16_i7x16_add
                push(0x21); push(vi.dst_reg);
                break;
            case V_CMP_GT_I32:
                push(0x20); push(vi.src0);
                push(0x20); push(vi.src1);
                push(0xfd); push_u32(0xb7); // i32x4.gt_s
                push(0x21); push(vi.dst_reg);
                break;
            case V_FMUL_F32:
                push(0x20); push(vi.src0);
                push(0x20); push(vi.src1);
                push(0xfd); push_u32(0xe6);
                push(0x21); push(vi.dst_reg);
                break;
            case V_FADD_F32:
                push(0x20); push(vi.src0);
                push(0x20); push(vi.src1);
                push(0xfd); push_u32(0xe4);
                push(0x21); push(vi.dst_reg);
                break;
            case V_FSUB_F32:
                push(0x20); push(vi.src0);
                push(0x20); push(vi.src1);
                push(0xfd); push_u32(0xe5);
                push(0x21); push(vi.dst_reg);
                break;
            case V_STORE_128:
                push(0x20); push(vi.buf_idx);
                push(0x20); push(vi.src0);
                push(0xfd); push_u32(0x0b); push(0x04); push(0x00); // v128.store
                break;
            case V_END:
                push(0x0b);
                break;
        }
    }
    return pos;
}

void execute_scalar_kernel(const LoopKernel &k, Buffers &bufs) {
    float fregs[32]{};
    int32_t iregs[32]{};

    for (uint32_t i = 0; i < k.trip_count; i++) {
        for (uint32_t si = 0; si < k.scalar_count; si++) {
            const ScalarInsn &s = k.scalar[si];
            switch (s.op) {
                case S_LOAD_F32:
                    fregs[si] = (s.buf_idx == 0) ? bufs.f_a[i] : (s.buf_idx == 1 ? bufs.f_b[i] : bufs.f_c[i]);
                    break;
                case S_LOAD_I32:
                    iregs[si] = (s.buf_idx == 0) ? bufs.i_a[i] : bufs.i_b[i];
                    break;
                case S_LOAD_I8:
                    iregs[si] = (int32_t)si; // tag index for dot4
                    break;
                case S_FMUL:
                    fregs[si] = fregs[s.lhs] * fregs[s.rhs];
                    break;
                case S_FADD:
                    fregs[si] = fregs[s.lhs] + fregs[s.rhs];
                    break;
                case S_FSUB:
                    fregs[si] = fregs[s.lhs] - fregs[s.rhs];
                    break;
                case S_CMP_GT_I32:
                    iregs[si] = (iregs[s.lhs] > iregs[s.rhs]) ? -1 : 0;
                    break;
                case S_SELECT_I32:
                    iregs[si] = (iregs[s.aux] != 0) ? iregs[s.lhs] : iregs[s.rhs];
                    break;
                case S_F2I_SAT:
                    iregs[si] = (int32_t)fregs[s.lhs];
                    break;
                case S_DOT4_I8_I7_ADD: {
                    int32_t acc = iregs[s.aux];
                    for (uint32_t lane = 0; lane < 4; lane++) {
                        acc += (int32_t)bufs.b_a[i * 4 + lane] * (int32_t)bufs.b_b[i * 4 + lane];
                    }
                    iregs[si] = acc;
                    break;
                }
                case S_STORE_F32:
                    bufs.f_out_scalar[i] = fregs[s.lhs];
                    break;
                case S_STORE_I32:
                    bufs.i_out_scalar[i] = iregs[s.lhs];
                    break;
            }
        }
    }
}

/* Tail-called Wasm 3.0 relaxed-simd threaded interpreter over lowered VecInsn stream */
struct ExecCtx {
    const LoopKernel *k;
    Buffers *bufs;
    uint32_t iter;
    v128_t vregs[16];
};

static void dispatch_vec(ExecCtx &ctx, uint32_t pc);

static void step_vec(ExecCtx &ctx, uint32_t pc) {
    const VecInsn &vi = ctx.k->vec[pc];
    uint32_t i = ctx.iter;
    switch (vi.op) {
        case V_LOAD_128: {
            const void *ptr = nullptr;
            if (vi.buf_idx == 0) ptr = &ctx.bufs->f_a[i];
            else if (vi.buf_idx == 1) ptr = &ctx.bufs->f_b[i];
            else if (vi.buf_idx == 2) ptr = &ctx.bufs->f_c[i];
            else if (vi.buf_idx == 10) ptr = &ctx.bufs->b_a[i * 4];
            else if (vi.buf_idx == 11) ptr = &ctx.bufs->b_b[i * 4];
            else if (vi.buf_idx == 20) ptr = &ctx.bufs->i_a[i];
            else ptr = &ctx.bufs->i_b[i];
            ctx.vregs[vi.dst_reg] = wasm_v128_load(ptr);
            __attribute__((musttail)) return dispatch_vec(ctx, pc + 1);
        }
        case V_RELAXED_MADD_F32:
            ctx.vregs[vi.dst_reg] = wasm_f32x4_relaxed_madd(ctx.vregs[vi.src0], ctx.vregs[vi.src1], ctx.vregs[vi.src2]);
            __attribute__((musttail)) return dispatch_vec(ctx, pc + 1);
        case V_RELAXED_NMADD_F32:
            ctx.vregs[vi.dst_reg] = wasm_f32x4_relaxed_nmadd(ctx.vregs[vi.src0], ctx.vregs[vi.src1], ctx.vregs[vi.src2]);
            __attribute__((musttail)) return dispatch_vec(ctx, pc + 1);
        case V_RELAXED_LANESELECT_I32:
            ctx.vregs[vi.dst_reg] = wasm_i32x4_relaxed_laneselect(ctx.vregs[vi.src0], ctx.vregs[vi.src1], ctx.vregs[vi.src2]);
            __attribute__((musttail)) return dispatch_vec(ctx, pc + 1);
        case V_RELAXED_TRUNC_F32_S:
            ctx.vregs[vi.dst_reg] = wasm_i32x4_relaxed_trunc_f32x4(ctx.vregs[vi.src0]);
            __attribute__((musttail)) return dispatch_vec(ctx, pc + 1);
        case V_RELAXED_DOT_I8_I7_ADD:
            ctx.vregs[vi.dst_reg] = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(ctx.vregs[vi.src0], ctx.vregs[vi.src1], ctx.vregs[vi.src2]);
            __attribute__((musttail)) return dispatch_vec(ctx, pc + 1);
        case V_CMP_GT_I32:
            ctx.vregs[vi.dst_reg] = wasm_i32x4_gt(ctx.vregs[vi.src0], ctx.vregs[vi.src1]);
            __attribute__((musttail)) return dispatch_vec(ctx, pc + 1);
        case V_FMUL_F32:
            ctx.vregs[vi.dst_reg] = wasm_f32x4_mul(ctx.vregs[vi.src0], ctx.vregs[vi.src1]);
            __attribute__((musttail)) return dispatch_vec(ctx, pc + 1);
        case V_FADD_F32:
            ctx.vregs[vi.dst_reg] = wasm_f32x4_add(ctx.vregs[vi.src0], ctx.vregs[vi.src1]);
            __attribute__((musttail)) return dispatch_vec(ctx, pc + 1);
        case V_FSUB_F32:
            ctx.vregs[vi.dst_reg] = wasm_f32x4_sub(ctx.vregs[vi.src0], ctx.vregs[vi.src1]);
            __attribute__((musttail)) return dispatch_vec(ctx, pc + 1);
        case V_STORE_128: {
            void *dst = (vi.buf_idx >= 20) ? (void *)&ctx.bufs->i_out_vec[i] : (void *)&ctx.bufs->f_out_vec[i];
            wasm_v128_store(dst, ctx.vregs[vi.src0]);
            __attribute__((musttail)) return dispatch_vec(ctx, pc + 1);
        }
        case V_END:
            return;
    }
}

static void dispatch_vec(ExecCtx &ctx, uint32_t pc) {
    if (ctx.k->vec[pc].op == V_END) return;
    __attribute__((musttail)) return step_vec(ctx, pc);
}

void execute_vector_kernel_musttail(const LoopKernel &k, Buffers &bufs) {
    ExecCtx ctx{};
    ctx.k = &k;
    ctx.bufs = &bufs;
    for (uint32_t i = 0; i < k.trip_count; i += 4) {
        ctx.iter = i;
        dispatch_vec(ctx, 0);
    }
}

} // namespace rsimd
