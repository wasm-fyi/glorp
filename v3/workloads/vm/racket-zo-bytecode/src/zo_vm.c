#include "zo_vm.h"
#include "glorp_shim.h"

#define ZO_STACK_MAX 4096
#define ZO_LOCALS_MAX 2048
#define ZO_MARKS_BUF_MAX 256

static ZoInsn g_code[ZO_MAX_INSNS];
static int32_t g_code_len = 0;
static ZoChunk g_chunks[ZO_MAX_CHUNKS];
static int32_t g_chunk_count = 0;

static int64_t g_stack[ZO_STACK_MAX];
static int32_t g_sp = 0;
static int64_t g_locals[ZO_LOCALS_MAX];
static int32_t g_ltop = 0;
static int64_t g_marks_scratch[ZO_MARKS_BUF_MAX];

static uint64_t g_ops_executed = 0;
static uint64_t g_tail_calls = 0;

void zo_init(void) {
    g_code_len = 0;
    g_chunk_count = 0;
    g_sp = 0;
    g_ltop = 0;
    g_ops_executed = 0;
    g_tail_calls = 0;
    rk_reset();
}

static int32_t begin_chunk(int32_t n_params, int32_t n_locals) {
    int32_t id = g_chunk_count++;
    g_chunks[id].start_pc = g_code_len;
    g_chunks[id].end_pc = g_code_len;
    g_chunks[id].n_params = n_params;
    g_chunks[id].n_locals = n_locals;
    return id;
}

static void end_chunk(int32_t id) {
    g_chunks[id].end_pc = g_code_len;
}

static int32_t emit(uint8_t op, int32_t a0, int32_t a1, int64_t imm) {
    int32_t idx = g_code_len++;
    g_code[idx].op = op;
    g_code[idx].arg0 = a0;
    g_code[idx].arg1 = a1;
    g_code[idx].imm64 = imm;
    return idx;
}

static void patch_a0(int32_t idx, int32_t a0) {
    g_code[idx].arg0 = a0;
}
static void patch_imm(int32_t idx, int64_t imm) {
    g_code[idx].imm64 = imm;
}

static int64_t eval_ccm_sum(int32_t key) {
    int32_t cnt = rk_collect_marks(key, (uint32_t)(uintptr_t)g_marks_scratch, ZO_MARKS_BUF_MAX);
    int64_t acc = 0;
    for (int32_t i = 0; i < cnt; i++) {
        acc = acc * 31 + g_marks_scratch[i] + (int64_t)(i + 1);
    }
    return acc;
}

int64_t zo_exec_range(int32_t chunk_id, int32_t start_pc, int32_t end_pc, int32_t depth) {
    if (depth > 96) return 0;
    int32_t fid = rk_push_frame();
    int32_t lbase = g_ltop;
    int32_t nloc = g_chunks[chunk_id].n_locals;
    if (lbase + nloc > ZO_LOCALS_MAX) {
        rk_pop_frame(fid);
        return 0;
    }
    /* Arguments were placed at [g_sp - n_params .. g_sp) */
    int32_t npar = g_chunks[chunk_id].n_params;
    for (int32_t i = 0; i < nloc; i++) g_locals[lbase + i] = 0;
    if (g_sp >= npar) {
        for (int32_t i = 0; i < npar; i++) {
            g_locals[lbase + i] = g_stack[g_sp - npar + i];
        }
        g_sp -= npar;
    }
    g_ltop = lbase + nloc;

    int32_t pc = start_pc;
    int64_t ret = 0;

    while (pc < end_pc) {
        ZoInsn ins = g_code[pc++];
        g_ops_executed++;

        switch (ins.op) {
        case ZOP_CONST_I64:
            g_stack[g_sp++] = ins.imm64;
            break;
        case ZOP_LOCAL_REF:
            g_stack[g_sp++] = g_locals[lbase + ins.arg0];
            break;
        case ZOP_LOCAL_SET:
            g_locals[lbase + ins.arg0] = g_stack[g_sp - 1];
            break;
        case ZOP_DROP:
            if (g_sp > 0) g_sp--;
            break;
        case ZOP_DUP:
            g_stack[g_sp] = g_stack[g_sp - 1];
            g_sp++;
            break;
        case ZOP_ADD: {
            int64_t b = g_stack[--g_sp];
            g_stack[g_sp - 1] += b;
            break;
        }
        case ZOP_SUB: {
            int64_t b = g_stack[--g_sp];
            g_stack[g_sp - 1] -= b;
            break;
        }
        case ZOP_MUL: {
            int64_t b = g_stack[--g_sp];
            g_stack[g_sp - 1] *= b;
            break;
        }
        case ZOP_DIV: {
            int64_t b = g_stack[--g_sp];
            g_stack[g_sp - 1] = (b != 0) ? (g_stack[g_sp - 1] / b) : 0;
            break;
        }
        case ZOP_MOD: {
            int64_t b = g_stack[--g_sp];
            g_stack[g_sp - 1] = (b != 0) ? (g_stack[g_sp - 1] % b) : 0;
            break;
        }
        case ZOP_XOR: {
            int64_t b = g_stack[--g_sp];
            g_stack[g_sp - 1] ^= b;
            break;
        }
        case ZOP_LT: {
            int64_t b = g_stack[--g_sp];
            g_stack[g_sp - 1] = (g_stack[g_sp - 1] < b) ? 1 : 0;
            break;
        }
        case ZOP_EQ: {
            int64_t b = g_stack[--g_sp];
            g_stack[g_sp - 1] = (g_stack[g_sp - 1] == b) ? 1 : 0;
            break;
        }
        case ZOP_JMP:
            pc = ins.arg0;
            break;
        case ZOP_JZ: {
            int64_t cond = g_stack[--g_sp];
            if (cond == 0) pc = ins.arg0;
            break;
        }
        case ZOP_CALL: {
            int32_t cid = ins.arg0;
            int64_t res = zo_exec_range(cid, g_chunks[cid].start_pc, g_chunks[cid].end_pc, depth + 1);
            g_stack[g_sp++] = res;
            break;
        }
        case ZOP_TAIL_CALL: {
            /* Tail call: reuse current WasmGC mark frame! */
            int32_t cid = ins.arg0;
            int32_t tnpar = g_chunks[cid].n_params;
            int32_t tnloc = g_chunks[cid].n_locals;
            g_tail_calls++;
            if (g_sp >= tnpar) {
                for (int32_t i = 0; i < tnpar; i++) {
                    g_locals[lbase + i] = g_stack[g_sp - tnpar + i];
                }
                g_sp -= tnpar;
            }
            for (int32_t i = tnpar; i < tnloc; i++) g_locals[lbase + i] = 0;
            g_ltop = lbase + tnloc;
            chunk_id = cid;
            pc = g_chunks[cid].start_pc;
            end_pc = g_chunks[cid].end_pc;
            break;
        }
        case ZOP_RET:
            ret = (g_sp > 0) ? g_stack[--g_sp] : 0;
            g_ltop = lbase;
            rk_pop_frame(fid);
            return ret;
        case ZOP_WCM_SET: {
            int64_t val = g_stack[--g_sp];
            rk_set_mark(ins.arg0, val);
            break;
        }
        case ZOP_CCM_SUM:
            g_stack[g_sp++] = eval_ccm_sum(ins.arg0);
            break;
        case ZOP_CCM_LEN:
            g_stack[g_sp++] = (int64_t)rk_collect_marks(
                ins.arg0, (uint32_t)(uintptr_t)g_marks_scratch, ZO_MARKS_BUF_MAX);
            break;
        case ZOP_PROMPT: {
            int32_t body_end = (int32_t)ins.imm64;
            int32_t saved_sp = g_sp;
            int32_t saved_ltop = g_ltop;
            int64_t pres = rk_call_with_prompt(
                ins.arg0, ins.arg1, chunk_id, pc, body_end, depth + 1);
            g_sp = saved_sp;
            g_ltop = saved_ltop;
            g_stack[g_sp++] = pres;
            pc = body_end;
            break;
        }
        case ZOP_ABORT: {
            int64_t aval = g_stack[--g_sp];
            rk_abort(ins.arg0, aval);
            break;
        }
        default:
            break;
        }
    }

    g_ltop = lbase;
    rk_pop_frame(fid);
    return ret;
}

int64_t zo_run_chunk(int32_t chunk_id, const int64_t *args, int32_t argc) {
    g_sp = 0;
    g_ltop = 0;
    for (int32_t i = 0; i < argc; i++) {
        g_stack[g_sp++] = args[i];
    }
    return zo_exec_range(chunk_id, g_chunks[chunk_id].start_pc, g_chunks[chunk_id].end_pc, 0);
}

int32_t zo_build_programs(int32_t *out_entry_chunks) {
    /* Chunk 0: non-tail recursive continuation mark builder
       (define (rec-wcm n acc)
         (if (= n 0) (+ (ccm-sum KEY_1) (ccm-len KEY_1))
           (with-continuation-mark KEY_1 (* n 7)
             (+ (rec-wcm (- n 1) acc) n)))) */
    int32_t c_nontail = begin_chunk(2, 2);
    emit(ZOP_LOCAL_REF, 0, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 0);
    emit(ZOP_EQ, 0, 0, 0);
    int32_t jz_rec = emit(ZOP_JZ, 0, 0, 0);
    emit(ZOP_CCM_SUM, 1, 0, 0);
    emit(ZOP_CCM_LEN, 1, 0, 0);
    emit(ZOP_ADD, 0, 0, 0);
    emit(ZOP_RET, 0, 0, 0);
    patch_a0(jz_rec, g_code_len);
    emit(ZOP_LOCAL_REF, 0, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 7);
    emit(ZOP_MUL, 0, 0, 0);
    emit(ZOP_WCM_SET, 1, 0, 0); /* mark key 1 on current frame */
    emit(ZOP_LOCAL_REF, 0, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 1);
    emit(ZOP_SUB, 0, 0, 0);
    emit(ZOP_LOCAL_REF, 1, 0, 0);
    emit(ZOP_CALL, c_nontail, 2, 0);
    emit(ZOP_LOCAL_REF, 0, 0, 0);
    emit(ZOP_ADD, 0, 0, 0);
    emit(ZOP_RET, 0, 0, 0);
    end_chunk(c_nontail);

    /* Chunk 1: tail-recursive continuation mark loop (overwrites mark in same frame!)
       (define (tail-wcm n acc)
         (with-continuation-mark KEY_2 (+ (* n 13) acc)
           (if (= n 0) (+ (ccm-sum KEY_2) (ccm-len KEY_2))
             (tail-wcm (- n 1) (+ acc n))))) */
    int32_t c_tail = begin_chunk(2, 2);
    emit(ZOP_LOCAL_REF, 0, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 13);
    emit(ZOP_MUL, 0, 0, 0);
    emit(ZOP_LOCAL_REF, 1, 0, 0);
    emit(ZOP_ADD, 0, 0, 0);
    emit(ZOP_WCM_SET, 2, 0, 0);
    emit(ZOP_LOCAL_REF, 0, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 0);
    emit(ZOP_EQ, 0, 0, 0);
    int32_t jz_tail = emit(ZOP_JZ, 0, 0, 0);
    emit(ZOP_CCM_SUM, 2, 0, 0);
    emit(ZOP_CCM_LEN, 2, 0, 0);
    emit(ZOP_ADD, 0, 0, 0);
    emit(ZOP_RET, 0, 0, 0);
    patch_a0(jz_tail, g_code_len);
    emit(ZOP_LOCAL_REF, 0, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 1);
    emit(ZOP_SUB, 0, 0, 0);
    emit(ZOP_LOCAL_REF, 1, 0, 0);
    emit(ZOP_LOCAL_REF, 0, 0, 0);
    emit(ZOP_ADD, 0, 0, 0);
    emit(ZOP_TAIL_CALL, c_tail, 2, 0);
    end_chunk(c_tail);

    /* Chunk 2: recursive search that aborts to outer prompt tag 10 or inner tag 20 */
    int32_t c_search = begin_chunk(2, 2); /* (depth, key) */
    emit(ZOP_LOCAL_REF, 1, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 100);
    emit(ZOP_ADD, 0, 0, 0);
    emit(ZOP_WCM_SET, 3, 0, 0);
    emit(ZOP_LOCAL_REF, 0, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 0);
    emit(ZOP_EQ, 0, 0, 0);
    int32_t jz_base = emit(ZOP_JZ, 0, 0, 0);
    /* If key % 3 == 0 abort to tag 10 (outer); if key % 3 == 1 abort to tag 20 (inner) */
    emit(ZOP_LOCAL_REF, 1, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 3);
    emit(ZOP_MOD, 0, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 0);
    emit(ZOP_EQ, 0, 0, 0);
    int32_t jz_inner = emit(ZOP_JZ, 0, 0, 0);
    emit(ZOP_CCM_SUM, 3, 0, 0);
    emit(ZOP_ABORT, 10, 0, 0);
    patch_a0(jz_inner, g_code_len);
    emit(ZOP_LOCAL_REF, 1, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 3);
    emit(ZOP_MOD, 0, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 1);
    emit(ZOP_EQ, 0, 0, 0);
    int32_t jz_ret = emit(ZOP_JZ, 0, 0, 0);
    emit(ZOP_CCM_SUM, 3, 0, 0);
    emit(ZOP_ABORT, 20, 0, 0);
    patch_a0(jz_ret, g_code_len);
    emit(ZOP_CCM_SUM, 3, 0, 0);
    emit(ZOP_RET, 0, 0, 0);
    patch_a0(jz_base, g_code_len);
    emit(ZOP_LOCAL_REF, 0, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 1);
    emit(ZOP_SUB, 0, 0, 0);
    emit(ZOP_LOCAL_REF, 1, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 7);
    emit(ZOP_ADD, 0, 0, 0);
    emit(ZOP_CALL, c_search, 2, 0);
    emit(ZOP_CONST_I64, 0, 0, 5);
    emit(ZOP_ADD, 0, 0, 0);
    emit(ZOP_RET, 0, 0, 0);
    end_chunk(c_search);

    /* Chunk 3: nested prompt harness: outer tag 10 (handler 1) wrapping inner tag 20 (handler 2) */
    int32_t c_prompt_harness = begin_chunk(1, 3); /* (n_iters) */
    emit(ZOP_CONST_I64, 0, 0, 0);
    emit(ZOP_LOCAL_SET, 1, 0, 0); /* acc */
    emit(ZOP_DROP, 0, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 0);
    emit(ZOP_LOCAL_SET, 2, 0, 0); /* i */
    emit(ZOP_DROP, 0, 0, 0);

    int32_t loop_pc = g_code_len;
    emit(ZOP_LOCAL_REF, 2, 0, 0);
    emit(ZOP_LOCAL_REF, 0, 0, 0);
    emit(ZOP_LT, 0, 0, 0);
    int32_t jz_done = emit(ZOP_JZ, 0, 0, 0);

    /* Outer prompt tag 10, handler 1 */
    int32_t p_outer = emit(ZOP_PROMPT, 10, 1, 0);
    /* Inner prompt tag 20, handler 2 */
    int32_t p_inner = emit(ZOP_PROMPT, 20, 2, 0);
    emit(ZOP_CONST_I64, 0, 0, 5); /* depth 5 */
    emit(ZOP_LOCAL_REF, 2, 0, 0);
    emit(ZOP_CALL, c_search, 2, 0);
    emit(ZOP_RET, 0, 0, 0);
    patch_imm(p_inner, (int64_t)g_code_len);
    emit(ZOP_CONST_I64, 0, 0, 11);
    emit(ZOP_ADD, 0, 0, 0);
    emit(ZOP_RET, 0, 0, 0);
    patch_imm(p_outer, (int64_t)g_code_len);

    emit(ZOP_LOCAL_REF, 1, 0, 0);
    emit(ZOP_ADD, 0, 0, 0);
    emit(ZOP_LOCAL_SET, 1, 0, 0);
    emit(ZOP_DROP, 0, 0, 0);

    emit(ZOP_LOCAL_REF, 2, 0, 0);
    emit(ZOP_CONST_I64, 0, 0, 1);
    emit(ZOP_ADD, 0, 0, 0);
    emit(ZOP_LOCAL_SET, 2, 0, 0);
    emit(ZOP_DROP, 0, 0, 0);
    emit(ZOP_JMP, loop_pc, 0, 0);

    patch_a0(jz_done, g_code_len);
    emit(ZOP_LOCAL_REF, 1, 0, 0);
    emit(ZOP_RET, 0, 0, 0);
    end_chunk(c_prompt_harness);

    out_entry_chunks[0] = c_nontail;
    out_entry_chunks[1] = c_tail;
    out_entry_chunks[2] = c_prompt_harness;
    return 3;
}

uint64_t zo_get_ops_count(void) { return g_ops_executed; }
uint64_t zo_get_tail_calls_count(void) { return g_tail_calls; }
