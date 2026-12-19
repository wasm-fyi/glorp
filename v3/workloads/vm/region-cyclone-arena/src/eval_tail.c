#include <stdint.h>
#include <stddef.h>

extern uint32_t rt_letregion_enter(void);
extern void rt_letregion_exit(uint32_t slot);
extern void *rt_ralloc(uint32_t slot, uint64_t size);
extern int32_t rt_check_outlives(uint32_t owner_slot, uint32_t target_slot);

/* Region-annotated AST & bytecode state machine evaluated via Wasm 3.0 tail-call */
typedef enum {
    ROP_PUSH_IMM = 0,
    ROP_LETREGION,
    ROP_ENDREGION,
    ROP_RALLOC_VEC,
    ROP_FOLD_REGION_VEC,
    ROP_COPY_OUT,
    ROP_CHECK_OUTLIVES,
    ROP_DONE
} RegionOp;

typedef struct {
    uint8_t op;
    uint32_t reg_idx;
    uint64_t imm;
} RegionInsn;

typedef struct {
    uint64_t len;
    uint64_t *data;
} RegVec;

typedef struct {
    const RegionInsn *insns;
    uint32_t pc;
    uint32_t count;
    uint32_t reg_stack[16];
    uint32_t reg_sp;
    RegVec *vecs[16];
    uint64_t acc;
    uint64_t steps;
} EvalState;

typedef uint64_t (*StepFn)(EvalState *st);

static uint64_t step_dispatch(EvalState *st);

static uint64_t op_letregion(EvalState *st) {
    uint32_t slot = rt_letregion_enter();
    if (st->reg_sp < 16) {
        st->reg_stack[st->reg_sp++] = slot;
    }
    st->pc++;
    st->steps++;
    __attribute__((musttail)) return step_dispatch(st);
}

static uint64_t op_endregion(EvalState *st) {
    if (st->reg_sp > 0) {
        uint32_t slot = st->reg_stack[--st->reg_sp];
        rt_letregion_exit(slot);
    }
    st->pc++;
    st->steps++;
    __attribute__((musttail)) return step_dispatch(st);
}

static uint64_t op_ralloc_vec(EvalState *st) {
    const RegionInsn *ins = &st->insns[st->pc];
    uint32_t rslot = st->reg_stack[ins->reg_idx];
    uint64_t n = ins->imm;
    RegVec *v = (RegVec *)rt_ralloc(rslot, sizeof(RegVec));
    uint64_t *buf = (uint64_t *)rt_ralloc(rslot, n * sizeof(uint64_t));
    if (v && buf) {
        v->len = n;
        for (uint64_t i = 0; i < n; i++) {
            buf[i] = (i * 6364136223846793005ULL + st->acc + (uint64_t)st->pc) ^ (i << 7);
        }
        v->data = buf;
        st->vecs[ins->reg_idx] = v;
    }
    st->pc++;
    st->steps++;
    __attribute__((musttail)) return step_dispatch(st);
}

static uint64_t op_fold_vec(EvalState *st) {
    const RegionInsn *ins = &st->insns[st->pc];
    RegVec *v = st->vecs[ins->reg_idx];
    if (v && v->data) {
        uint64_t s = 0;
        for (uint64_t i = 0; i < v->len; i++) {
            s = (s * 1315423911ULL) ^ v->data[i];
        }
        st->acc ^= s;
    }
    st->pc++;
    st->steps++;
    __attribute__((musttail)) return step_dispatch(st);
}

static uint64_t op_copy_out(EvalState *st) {
    /* Copy filtered summary vector from inner region (reg_idx) to outer region (reg_idx - 1) */
    const RegionInsn *ins = &st->insns[st->pc];
    uint32_t src_idx = ins->reg_idx;
    uint32_t dst_idx = src_idx > 0 ? src_idx - 1 : 0;
    uint32_t dst_slot = st->reg_stack[dst_idx];
    RegVec *src = st->vecs[src_idx];
    if (src && src->data && src->len >= 4) {
        uint64_t out_n = src->len / 4;
        RegVec *dst = (RegVec *)rt_ralloc(dst_slot, sizeof(RegVec));
        uint64_t *buf = (uint64_t *)rt_ralloc(dst_slot, out_n * sizeof(uint64_t));
        if (dst && buf) {
            dst->len = out_n;
            dst->data = buf;
            for (uint64_t i = 0; i < out_n; i++) {
                buf[i] = src->data[i * 4] ^ src->data[i * 4 + 1] ^ src->data[i * 4 + 2] ^ src->data[i * 4 + 3];
            }
            st->vecs[dst_idx] = dst;
        }
    }
    st->pc++;
    st->steps++;
    __attribute__((musttail)) return step_dispatch(st);
}

static uint64_t op_check_outlives(EvalState *st) {
    const RegionInsn *ins = &st->insns[st->pc];
    uint32_t owner = st->reg_stack[ins->reg_idx];
    uint32_t target = st->reg_stack[(uint32_t)ins->imm];
    int32_t ok = rt_check_outlives(owner, target);
    st->acc = (st->acc * 1099511628211ULL) ^ (uint64_t)(ok + 1);
    st->pc++;
    st->steps++;
    __attribute__((musttail)) return step_dispatch(st);
}

static uint64_t op_push_imm(EvalState *st) {
    st->acc ^= st->insns[st->pc].imm;
    st->pc++;
    st->steps++;
    __attribute__((musttail)) return step_dispatch(st);
}

static uint64_t op_done(EvalState *st) {
    return st->acc ^ (st->steps << 17);
}

static const StepFn g_dispatch[8] = {
    op_push_imm,
    op_letregion,
    op_endregion,
    op_ralloc_vec,
    op_fold_vec,
    op_copy_out,
    op_check_outlives,
    op_done
};

static uint64_t step_dispatch(EvalState *st) {
    if (st->pc >= st->count) {
        return st->acc ^ (st->steps << 17);
    }
    uint8_t op = st->insns[st->pc].op;
    if (op >= 8) op = ROP_DONE;
    __attribute__((musttail)) return g_dispatch[op](st);
}

uint64_t eval_region_program(uint64_t seed) {
    RegionInsn prog[128];
    uint32_t n = 0;

    /* Outer region r0 */
    prog[n++] = (RegionInsn){ ROP_LETREGION, 0, 0 };
    prog[n++] = (RegionInsn){ ROP_PUSH_IMM, 0, seed };

    /* Nested letregion waves allocating multi-slab vectors, checking outlives, copying summaries out, and dropping O(1) */
    for (uint32_t w = 0; w < 12; w++) {
        prog[n++] = (RegionInsn){ ROP_LETREGION, 1, 0 };
        prog[n++] = (RegionInsn){ ROP_RALLOC_VEC, 1, 640 + w * 48 }; /* > 4 KiB => multi-slab chain! */
        prog[n++] = (RegionInsn){ ROP_CHECK_OUTLIVES, 1, 0 };        /* valid: r1 stores ref to r0 */
        prog[n++] = (RegionInsn){ ROP_CHECK_OUTLIVES, 0, 1 };        /* rejected: r0 cannot hold ref to r1 */
        prog[n++] = (RegionInsn){ ROP_FOLD_REGION_VEC, 1, 0 };
        prog[n++] = (RegionInsn){ ROP_COPY_OUT, 1, 0 };
        prog[n++] = (RegionInsn){ ROP_ENDREGION, 1, 0 };
        prog[n++] = (RegionInsn){ ROP_FOLD_REGION_VEC, 0, 0 };
    }
    prog[n++] = (RegionInsn){ ROP_ENDREGION, 0, 0 };
    prog[n++] = (RegionInsn){ ROP_DONE, 0, 0 };

    EvalState st;
    st.insns = prog;
    st.pc = 0;
    st.count = n;
    st.reg_sp = 0;
    st.acc = 0x9E3779B97F4A7C15ULL;
    st.steps = 0;
    for (int i = 0; i < 16; i++) {
        st.reg_stack[i] = 0;
        st.vecs[i] = 0;
    }
    return step_dispatch(&st);
}
