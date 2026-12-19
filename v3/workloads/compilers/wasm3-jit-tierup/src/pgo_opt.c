#include "wasm_ir.h"
#include "glorp_shim.h"
#include <string.h>

/* =========================================================================
 * Lightweight PGO Stack-Machine Profiler (collects exact edge counts)
 * ========================================================================= */
#define PGO_MAX_STACK 64
#define PGO_MAX_LOCALS 16
#define PGO_MAX_CTRL 16
#define PGO_MAX_INS 256
#define PGO_MAX_DEPTH 48
#define PGO_MAX_STEPS 2500
#define PGO_MEM_SIZE 256

typedef struct {
    uint8_t  kind;
    uint16_t start_pc;  /* for loop */
    uint16_t end_pc;    /* matching end */
    uint16_t else_pc;   /* matching else (0 if none) */
} PgoCtrl;

typedef struct {
    uint16_t j_end[PGO_MAX_INS];
    uint16_t j_else[PGO_MAX_INS];
    int32_t  locals[PGO_MAX_LOCALS];
    int32_t  stack[PGO_MAX_STACK];
    PgoCtrl  ctrl[PGO_MAX_CTRL];
} PgoFrame;

typedef struct {
    const WasmModule *mod;
    PgoFrame *frames;
    int32_t  globals[16];
    uint8_t  mem[PGO_MEM_SIZE];
    uint32_t steps;
} PgoVM;

static void build_jump_table(const WasmFunc *f, uint16_t *j_end, uint16_t *j_else) {
    uint16_t stk[32];
    uint32_t sp = 0;
    for (uint32_t i = 0; i < f->num_ins; i++) {
        j_end[i] = (uint16_t)(f->num_ins - 1);
        j_else[i] = 0;
        uint8_t op = f->ins[i].opcode;
        if (op == OP_BLOCK || op == OP_LOOP || op == OP_IF) {
            if (sp < 32) stk[sp++] = (uint16_t)i;
        } else if (op == OP_ELSE) {
            if (sp > 0) j_else[stk[sp - 1]] = (uint16_t)i;
        } else if (op == OP_END) {
            if (sp > 0) {
                uint16_t open = stk[--sp];
                j_end[open] = (uint16_t)i;
                if (j_else[open] != 0) j_end[j_else[open]] = (uint16_t)i;
            }
        }
    }
}

static int32_t pgo_exec_func(PgoVM *vm, uint32_t fidx, const int32_t *args, uint32_t nargs, uint32_t depth) {
    if (fidx >= vm->mod->num_funcs || depth >= PGO_MAX_DEPTH || vm->steps >= PGO_MAX_STEPS) return 0;
    WasmFunc *f = &vm->mod->funcs[fidx];
    if (f->num_ins == 0 || f->num_ins > PGO_MAX_INS) return 0;
    f->pgo_calls++;

    PgoFrame *fr = &vm->frames[depth];
    build_jump_table(f, fr->j_end, fr->j_else);

    int32_t *locals = fr->locals;
    memset(locals, 0, sizeof(fr->locals));
    for (uint32_t i = 0; i < nargs && i < PGO_MAX_LOCALS; i++) locals[i] = args[i];

    int32_t *stack = fr->stack;
    int32_t sp = 0;

    PgoCtrl *ctrl = fr->ctrl;
    uint32_t csp = 0;
    ctrl[csp++] = (PgoCtrl){0, 0, (uint16_t)(f->num_ins - 1), 0};

    uint16_t *j_end = fr->j_end;
    uint16_t *j_else = fr->j_else;

    uint32_t pc = 0;
    while (pc < f->num_ins && vm->steps < PGO_MAX_STEPS) {
        vm->steps++;
        WasmInstr *ins = &f->ins[pc];
        uint8_t op = ins->opcode;
        switch (op) {
            case OP_NOP:
                pc++;
                break;
            case OP_UNREACHABLE:
                return 0;
            case OP_BLOCK:
            case OP_LOOP:
                if (csp < PGO_MAX_CTRL) {
                    ctrl[csp++] = (PgoCtrl){op, (uint16_t)pc, j_end[pc], 0};
                }
                pc++;
                break;
            case OP_IF: {
                int32_t cond = (sp > 0) ? stack[--sp] : 0;
                if (cond != 0) {
                    ins->taken_cnt++;
                    if (csp < PGO_MAX_CTRL) {
                        ctrl[csp++] = (PgoCtrl){OP_IF, (uint16_t)pc, j_end[pc], j_else[pc]};
                    }
                    pc++;
                } else {
                    ins->not_taken_cnt++;
                    if (j_else[pc] != 0) {
                        if (csp < PGO_MAX_CTRL) {
                            ctrl[csp++] = (PgoCtrl){OP_IF, (uint16_t)pc, j_end[pc], j_else[pc]};
                        }
                        pc = (uint32_t)j_else[pc] + 1;
                    } else {
                        pc = (uint32_t)j_end[pc] + 1;
                    }
                }
                break;
            }
            case OP_ELSE:
                if (csp > 1) {
                    uint32_t target = ctrl[--csp].end_pc;
                    pc = target + 1;
                } else {
                    pc++;
                }
                break;
            case OP_END:
                if (csp > 1) {
                    csp--;
                    pc++;
                } else {
                    return (sp > 0) ? stack[sp - 1] : 0;
                }
                break;
            case OP_BR: {
                uint32_t d = (uint32_t)ins->imm0;
                if (d >= csp) return (sp > 0) ? stack[sp - 1] : 0;
                uint32_t tidx = csp - 1 - d;
                PgoCtrl t = ctrl[tidx];
                if (t.kind == OP_LOOP) {
                    csp = tidx + 1;
                    pc = t.start_pc + 1;
                } else {
                    csp = tidx;
                    pc = t.end_pc + 1;
                }
                break;
            }
            case OP_BR_IF: {
                int32_t cond = (sp > 0) ? stack[--sp] : 0;
                if (cond != 0) {
                    ins->taken_cnt++;
                    uint32_t d = (uint32_t)ins->imm0;
                    if (d >= csp) return (sp > 0) ? stack[sp - 1] : 0;
                    uint32_t tidx = csp - 1 - d;
                    PgoCtrl t = ctrl[tidx];
                    if (t.kind == OP_LOOP) {
                        csp = tidx + 1;
                        pc = t.start_pc + 1;
                    } else {
                        csp = tidx;
                        pc = t.end_pc + 1;
                    }
                } else {
                    ins->not_taken_cnt++;
                    pc++;
                }
                break;
            }
            case OP_BR_TABLE: {
                uint32_t idx = (uint32_t)((sp > 0) ? stack[--sp] : 0);
                uint32_t d = (idx < ins->imm1) ? ins->br_targets[idx] : ins->br_targets[ins->imm1];
                if (d >= csp) return (sp > 0) ? stack[sp - 1] : 0;
                uint32_t tidx = csp - 1 - d;
                PgoCtrl t = ctrl[tidx];
                if (t.kind == OP_LOOP) {
                    csp = tidx + 1;
                    pc = t.start_pc + 1;
                } else {
                    csp = tidx;
                    pc = t.end_pc + 1;
                }
                break;
            }
            case OP_RETURN:
                return (sp > 0) ? stack[sp - 1] : 0;
            case OP_CALL:
            case OP_RETURN_CALL: {
                ins->taken_cnt++;
                uint32_t cf = (uint32_t)ins->imm0;
                if (cf < vm->mod->num_funcs) {
                    const FuncType *ct = &vm->mod->types[vm->mod->funcs[cf].type_idx];
                    int32_t cargs[8];
                    uint32_t np = ct->num_params;
                    for (int32_t k = (int32_t)np - 1; k >= 0; k--) {
                        cargs[k] = (sp > 0) ? stack[--sp] : 0;
                    }
                    int32_t rv = pgo_exec_func(vm, cf, cargs, np, depth + 1);
                    if (op == OP_RETURN_CALL) return rv;
                    if (ct->num_results > 0 && sp < PGO_MAX_STACK) stack[sp++] = rv;
                }
                pc++;
                break;
            }
            case OP_CALL_INDIRECT:
            case OP_RETURN_CALL_INDIRECT: {
                ins->taken_cnt++;
                uint32_t tidx = (uint32_t)ins->imm0;
                uint32_t eidx = (uint32_t)((sp > 0) ? stack[--sp] : 0);
                if (tidx < vm->mod->num_types && eidx < vm->mod->num_elem_funcs) {
                    uint32_t cf = vm->mod->elem_funcs[eidx];
                    const FuncType *ct = &vm->mod->types[tidx];
                    int32_t cargs[8];
                    uint32_t np = ct->num_params;
                    for (int32_t k = (int32_t)np - 1; k >= 0; k--) {
                        cargs[k] = (sp > 0) ? stack[--sp] : 0;
                    }
                    int32_t rv = pgo_exec_func(vm, cf, cargs, np, depth + 1);
                    if (op == OP_RETURN_CALL_INDIRECT) return rv;
                    if (ct->num_results > 0 && sp < PGO_MAX_STACK) stack[sp++] = rv;
                }
                pc++;
                break;
            }
            case OP_DROP:
                if (sp > 0) sp--;
                pc++;
                break;
            case OP_LOCAL_GET:
                if (sp < PGO_MAX_STACK) stack[sp++] = locals[(uint32_t)ins->imm0 & 15u];
                pc++;
                break;
            case OP_LOCAL_SET:
                if (sp > 0) locals[(uint32_t)ins->imm0 & 15u] = stack[--sp];
                pc++;
                break;
            case OP_LOCAL_TEE:
                if (sp > 0) locals[(uint32_t)ins->imm0 & 15u] = stack[sp - 1];
                pc++;
                break;
            case OP_GLOBAL_GET:
                if (sp < PGO_MAX_STACK) stack[sp++] = vm->globals[(uint32_t)ins->imm0 & 15u];
                pc++;
                break;
            case OP_GLOBAL_SET:
                if (sp > 0) vm->globals[(uint32_t)ins->imm0 & 15u] = stack[--sp];
                pc++;
                break;
            case OP_I32_LOAD: {
                uint32_t a = (uint32_t)((sp > 0) ? stack[--sp] : 0) + ins->imm1;
                a &= (PGO_MEM_SIZE - 4u);
                int32_t v = (int32_t)((uint32_t)vm->mem[a] | ((uint32_t)vm->mem[a + 1] << 8) |
                                      ((uint32_t)vm->mem[a + 2] << 16) | ((uint32_t)vm->mem[a + 3] << 24));
                if (sp < PGO_MAX_STACK) stack[sp++] = v;
                pc++;
                break;
            }
            case OP_I32_STORE: {
                int32_t v = (sp > 0) ? stack[--sp] : 0;
                uint32_t a = (uint32_t)((sp > 0) ? stack[--sp] : 0) + ins->imm1;
                a &= (PGO_MEM_SIZE - 4u);
                vm->mem[a]     = (uint8_t)(v & 0xFF);
                vm->mem[a + 1] = (uint8_t)((v >> 8) & 0xFF);
                vm->mem[a + 2] = (uint8_t)((v >> 16) & 0xFF);
                vm->mem[a + 3] = (uint8_t)((v >> 24) & 0xFF);
                pc++;
                break;
            }
            case OP_I32_CONST:
                if (sp < PGO_MAX_STACK) stack[sp++] = (int32_t)ins->imm0;
                pc++;
                break;
            case OP_I32_EQZ:
                if (sp > 0) stack[sp - 1] = (stack[sp - 1] == 0) ? 1 : 0;
                pc++;
                break;
            default: {
                if (sp >= 2) {
                    int32_t b = stack[--sp];
                    int32_t a = stack[--sp];
                    int32_t res = 0;
                    switch (op) {
                        case OP_I32_EQ:    res = (a == b); break;
                        case OP_I32_NE:    res = (a != b); break;
                        case OP_I32_LT_S:  res = (a < b); break;
                        case OP_I32_LT_U:  res = ((uint32_t)a < (uint32_t)b); break;
                        case OP_I32_GT_S:  res = (a > b); break;
                        case OP_I32_GT_U:  res = ((uint32_t)a > (uint32_t)b); break;
                        case OP_I32_LE_S:  res = (a <= b); break;
                        case OP_I32_GE_S:  res = (a >= b); break;
                        case OP_I32_GE_U:  res = ((uint32_t)a >= (uint32_t)b); break;
                        case OP_I32_ADD:   res = (int32_t)((uint32_t)a + (uint32_t)b); break;
                        case OP_I32_SUB:   res = (int32_t)((uint32_t)a - (uint32_t)b); break;
                        case OP_I32_MUL:   res = (int32_t)((uint32_t)a * (uint32_t)b); break;
                        case OP_I32_DIV_S: res = (b != 0 && !(a == (-2147483647 - 1) && b == -1)) ? (a / b) : 0; break;
                        case OP_I32_REM_S: res = (b != 0 && !(a == (-2147483647 - 1) && b == -1)) ? (a % b) : 0; break;
                        case OP_I32_AND:   res = a & b; break;
                        case OP_I32_OR:    res = a | b; break;
                        case OP_I32_XOR:   res = a ^ b; break;
                        case OP_I32_SHL:   res = (int32_t)((uint32_t)a << (b & 31)); break;
                        case OP_I32_SHR_S: res = a >> (b & 31); break;
                        case OP_I32_SHR_U: res = (int32_t)((uint32_t)a >> (b & 31)); break;
                        default: break;
                    }
                    stack[sp++] = res;
                }
                pc++;
                break;
            }
        }
    }
    return (sp > 0) ? stack[sp - 1] : 0;
}

static void run_pgo_profiler(WasmModule *mod, uint32_t seed, RecompileStats *st) {
    /* Find exported entry function "run" (or last function) */
    uint32_t entry_fn = mod->num_funcs > 0 ? mod->num_funcs - 1 : 0;
    for (uint32_t i = 0; i < mod->num_exports; i++) {
        if (mod->exports[i].kind == 0 && strcmp(mod->exports[i].name, "run") == 0) {
            entry_fn = mod->exports[i].index;
            break;
        }
    }
    if (entry_fn >= mod->num_funcs) return;

    PgoVM vm;
    memset(&vm, 0, sizeof(vm));
    vm.mod = mod;
    vm.frames = (PgoFrame *)glorp_calloc(PGO_MAX_DEPTH, sizeof(PgoFrame));
    if (!vm.frames) return;

    /* Run 4 deterministic profile workloads */
    const int32_t inputs[4] = {
        (int32_t)(12 + (seed & 7u)),
        (int32_t)(20 + ((seed >> 3) & 7u)),
        (int32_t)(28 + ((seed >> 6) & 7u)),
        (int32_t)(16 + ((seed >> 9) & 7u))
    };

    for (int t = 0; t < 4; t++) {
        vm.steps = 0;
        for (uint32_t g = 0; g < mod->num_globals && g < 16; g++) {
            vm.globals[g] = mod->globals[g].eval_val;
        }
        memset(vm.mem, 0, sizeof(vm.mem));
        int32_t arg = inputs[t];
        (void)pgo_exec_func(&vm, entry_fn, &arg, 1, 0);
        st->pgo_steps += vm.steps;
    }
}

/* =========================================================================
 * Tail-Called Pass Pipeline (Wasm 3.0 musttail chaining across passes!)
 * ========================================================================= */
typedef struct {
    WasmModule *mod;
    RecompileStats *st;
} OptCtx;

static void pass_promote_tail_calls(OptCtx *ctx);
static void pass_extended_const(OptCtx *ctx);
static void pass_branch_hints(OptCtx *ctx);
static void pass_peephole_dce(OptCtx *ctx);

/* Pass 1: Promote eligible tail-position calls to return_call / return_call_indirect */
static void pass_promote_tail_calls(OptCtx *ctx) {
    WasmModule *mod = ctx->mod;
    RecompileStats *st = ctx->st;
    for (uint32_t fi = 0; fi < mod->num_funcs; fi++) {
        WasmFunc *f = &mod->funcs[fi];
        for (uint32_t i = 0; i < f->num_ins; i++) {
            WasmInstr *ins = &f->ins[i];
            if (ins->dead || !(ins->flags & 1u)) continue;
            if (ins->opcode == OP_CALL) {
                ins->opcode = OP_RETURN_CALL;
                st->tail_calls_direct++;
            } else if (ins->opcode == OP_CALL_INDIRECT) {
                ins->opcode = OP_RETURN_CALL_INDIRECT;
                st->tail_calls_indirect++;
            } else {
                continue;
            }
            /* Eliminate redundant immediately following OP_RETURN */
            if (i + 1 < f->num_ins && f->ins[i + 1].opcode == OP_RETURN) {
                f->ins[i + 1].dead = 1;
                st->dead_insns_removed++;
            }
        }
    }
    __attribute__((musttail)) return pass_extended_const(ctx);
}

/* Pass 2: Rewrite offset global initializers & data segment offsets using Wasm 3.0 extended-const */
static void pass_extended_const(OptCtx *ctx) {
    WasmModule *mod = ctx->mod;
    RecompileStats *st = ctx->st;
    if (mod->num_globals < 2 || mod->globals[0].is_mut || mod->globals[0].val_type != VAL_I32) {
        __attribute__((musttail)) return pass_branch_hints(ctx);
    }

    int32_t base = mod->globals[0].eval_val;

    /* Rewrite immutable globals g1..gN as extended-const relative to global 0 */
    for (uint32_t g = 1; g < mod->num_globals; g++) {
        WasmGlobal *gl = &mod->globals[g];
        if (gl->is_mut || gl->val_type != VAL_I32) continue;
        int32_t delta = gl->eval_val - base;
        if (delta <= 0) continue;

        ConstExpr ce;
        memset(&ce, 0, sizeof(ce));
        ce.is_extended = 1;
        /* Express delta = q * 64 + r using extended-const mul+add when q >= 2, else global.get + add */
        int32_t q = delta / 64;
        int32_t r = delta % 64;
        ce.ops[0].opcode = OP_GLOBAL_GET; ce.ops[0].imm0 = 0;
        if (q >= 2 && r == 0) {
            ce.ops[1].opcode = OP_I32_CONST; ce.ops[1].imm0 = 64;
            ce.ops[2].opcode = OP_I32_CONST; ce.ops[2].imm0 = q;
            ce.ops[3].opcode = OP_I32_MUL;
            ce.ops[4].opcode = OP_I32_ADD;
            ce.count = 5;
        } else if (q >= 2) {
            ce.ops[1].opcode = OP_I32_CONST; ce.ops[1].imm0 = 64;
            ce.ops[2].opcode = OP_I32_CONST; ce.ops[2].imm0 = q;
            ce.ops[3].opcode = OP_I32_MUL;
            ce.ops[4].opcode = OP_I32_ADD;
            ce.ops[5].opcode = OP_I32_CONST; ce.ops[5].imm0 = r;
            ce.ops[6].opcode = OP_I32_ADD;
            ce.count = 7;
        } else {
            ce.ops[1].opcode = OP_I32_CONST; ce.ops[1].imm0 = delta;
            ce.ops[2].opcode = OP_I32_ADD;
            ce.count = 3;
        }
        gl->init = ce;
        st->extended_consts++;
    }

    /* Rewrite data segment active offsets relative to global 0 */
    for (uint32_t d = 0; d < mod->num_data_segs; d++) {
        WasmDataSeg *ds = &mod->data_segs[d];
        if (ds->offset.count == 1 && ds->offset.ops[0].opcode == OP_I32_CONST) {
            int32_t addr = (int32_t)ds->offset.ops[0].imm0;
            int32_t delta = addr - base;
            if (delta > 0) {
                ConstExpr ce;
                memset(&ce, 0, sizeof(ce));
                ce.is_extended = 1;
                ce.ops[0].opcode = OP_GLOBAL_GET; ce.ops[0].imm0 = 0;
                ce.ops[1].opcode = OP_I32_CONST;  ce.ops[1].imm0 = delta;
                ce.ops[2].opcode = OP_I32_ADD;
                ce.count = 3;
                ds->offset = ce;
                st->extended_consts++;
            }
        }
    }

    __attribute__((musttail)) return pass_branch_hints(ctx);
}

/* Pass 3: Annotate branches with Wasm 3.0 branch hints from PGO + static trap/loop heuristics */
static void pass_branch_hints(OptCtx *ctx) {
    WasmModule *mod = ctx->mod;
    RecompileStats *st = ctx->st;
    for (uint32_t fi = 0; fi < mod->num_funcs; fi++) {
        WasmFunc *f = &mod->funcs[fi];
        for (uint32_t i = 0; i < f->num_ins; i++) {
            WasmInstr *ins = &f->ins[i];
            if (ins->dead) continue;
            if (ins->opcode != OP_IF && ins->opcode != OP_BR_IF) continue;

            uint32_t total = ins->taken_cnt + ins->not_taken_cnt;
            int8_t hint = HINT_NONE;

            if (total >= 4) {
                /* High-confidence PGO signal */
                if (ins->taken_cnt * 100u >= total * 82u) {
                    hint = HINT_LIKELY;
                } else if (ins->taken_cnt * 100u <= total * 18u) {
                    hint = HINT_UNLIKELY;
                }
            }

            /* Static cold-trap heuristic: if followed immediately by OP_UNREACHABLE -> unlikely */
            if (hint == HINT_NONE && ins->opcode == OP_IF && i + 1 < f->num_ins) {
                if (f->ins[i + 1].opcode == OP_UNREACHABLE) {
                    hint = HINT_UNLIKELY;
                }
            }

            /* Static loop back-edge heuristic */
            if (hint == HINT_NONE && ins->opcode == OP_BR_IF && (ins->flags & 2u)) {
                hint = HINT_LIKELY;
            }

            ins->branch_hint = hint;
            if (hint == HINT_LIKELY) st->branch_hints_likely++;
            else if (hint == HINT_UNLIKELY) st->branch_hints_unlikely++;
        }
    }
    __attribute__((musttail)) return pass_peephole_dce(ctx);
}

/* Pass 4: Constant folding + dead instruction elimination */
static void pass_peephole_dce(OptCtx *ctx) {
    WasmModule *mod = ctx->mod;
    RecompileStats *st = ctx->st;
    for (uint32_t fi = 0; fi < mod->num_funcs; fi++) {
        WasmFunc *f = &mod->funcs[fi];
        bool unreachable_tail = false;

        for (uint32_t i = 0; i < f->num_ins; i++) {
            WasmInstr *ins = &f->ins[i];
            if (ins->dead) continue;

            uint8_t op = ins->opcode;
            if (op == OP_ELSE || op == OP_END) {
                unreachable_tail = false;
                continue;
            }

            if (unreachable_tail) {
                ins->dead = 1;
                st->dead_insns_removed++;
                continue;
            }

            if (op == OP_NOP) {
                ins->dead = 1;
                st->dead_insns_removed++;
                continue;
            }

            /* Constant fold: i32.const A; i32.const B; i32.add|sub|mul */
            if (op == OP_I32_CONST && i + 2 < f->num_ins &&
                !f->ins[i + 1].dead && f->ins[i + 1].opcode == OP_I32_CONST &&
                !f->ins[i + 2].dead) {
                uint8_t bop = f->ins[i + 2].opcode;
                if (bop == OP_I32_ADD || bop == OP_I32_SUB || bop == OP_I32_MUL) {
                    int32_t a = (int32_t)ins->imm0;
                    int32_t b = (int32_t)f->ins[i + 1].imm0;
                    int32_t r = 0;
                    if (bop == OP_I32_ADD) r = (int32_t)((uint32_t)a + (uint32_t)b);
                    else if (bop == OP_I32_SUB) r = (int32_t)((uint32_t)a - (uint32_t)b);
                    else r = (int32_t)((uint32_t)a * (uint32_t)b);
                    ins->imm0 = r;
                    f->ins[i + 1].dead = 1;
                    f->ins[i + 2].dead = 1;
                    st->peephole_folded++;
                    st->dead_insns_removed += 2;
                    i += 2;
                    continue;
                }
            }

            if (op == OP_RETURN || op == OP_RETURN_CALL || op == OP_RETURN_CALL_INDIRECT ||
                op == OP_BR || op == OP_BR_TABLE || op == OP_UNREACHABLE) {
                unreachable_tail = true;
            }
        }
    }
}

void pgo_and_optimize_module(WasmModule *mod, uint32_t profile_seed, RecompileStats *st) {
    run_pgo_profiler(mod, profile_seed, st);
    OptCtx ctx = {mod, st};
    pass_promote_tail_calls(&ctx);
}
