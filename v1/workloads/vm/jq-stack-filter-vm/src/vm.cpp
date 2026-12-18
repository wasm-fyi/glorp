#include "vm.hpp"
#include <string.h>

namespace jqvm {

void JqVM::reset() {
    code_len = 0;
    const_len = 0;
    sp = 0;
    arr_sp = 0;
    fork_sp = 0;
    call_sp = 0;
    out_len = 0;
    steps = 0;
    backtracks = 0;
    for (uint32_t i = 0; i < MAX_VARS; ++i) {
        vars[i] = jv_null();
        acc[i] = jv_null();
    }
    for (uint32_t i = 0; i < 16u; ++i) alt_hit[i] = 0;
}

int32_t JqVM::add_const(Jv v) {
    if (const_len >= MAX_CONSTS) return 0;
    int32_t id = static_cast<int32_t>(const_len++);
    consts[id] = v;
    return id;
}

uint32_t JqVM::emit(Op op, int32_t arg, int32_t imm) {
    if (code_len >= MAX_CODE) return 0;
    uint32_t idx = code_len++;
    code[idx] = {op, arg, imm};
    return idx;
}

void JqVM::patch_arg(uint32_t idx, int32_t arg) {
    code[idx].arg = arg;
}

void JqVM::push_fork(uint32_t pc, uint32_t save_sp, ForkKind kind, Jv cont, int64_t idx, int64_t lim) {
    if (fork_sp >= MAX_FORKS) return;
    ForkPoint& fp = forks[fork_sp++];
    fp.pc = pc;
    fp.sp = save_sp;
    fp.arr_sp = arr_sp;
    fp.call_sp = call_sp;
    fp.kind = kind;
    fp.container = cont;
    fp.idx = idx;
    fp.limit = lim;
    for (uint32_t i = 0; i < MAX_VARS; ++i) fp.saved_vars[i] = vars[i];
    uint32_t nstk = save_sp < 16u ? save_sp : 16u;
    for (uint32_t i = 0; i < nstk; ++i) fp.saved_stack[i] = stack[i];
}

bool JqVM::do_backtrack(uint32_t& pc) {
    backtracks++;
    if (fork_sp == 0u) return false;
    ForkPoint fp = forks[--fork_sp];
    sp = fp.sp;
    arr_sp = fp.arr_sp;
    call_sp = fp.call_sp;
    for (uint32_t i = 0; i < MAX_VARS; ++i) vars[i] = fp.saved_vars[i];
    uint32_t nstk = sp < 16u ? sp : 16u;
    for (uint32_t i = 0; i < nstk; ++i) stack[i] = fp.saved_stack[i];
    pc = fp.pc;

    if (fp.kind == FK_EACH_ARR) {
        if (fp.idx + 1 < fp.limit) {
            push_fork(fp.pc, fp.sp, FK_EACH_ARR, fp.container, fp.idx + 1, fp.limit);
        }
        stack[sp++] = fp.container.arr->elems[fp.idx];
    } else if (fp.kind == FK_EACH_OBJ) {
        if (fp.idx + 1 < fp.limit) {
            push_fork(fp.pc, fp.sp, FK_EACH_OBJ, fp.container, fp.idx + 1, fp.limit);
        }
        stack[sp++] = *(fp.container.obj->pairs[fp.idx].val);
    } else if (fp.kind == FK_RANGE) {
        if (fp.idx + 1 < fp.limit) {
            push_fork(fp.pc, fp.sp, FK_RANGE, jv_null(), fp.idx + 1, fp.limit);
        }
        stack[sp++] = jv_int(fp.idx);
    }
    return true;
}

bool JqVM::run(uint32_t start_pc, Jv input, uint64_t max_steps) {
    sp = 0;
    arr_sp = 0;
    fork_sp = 0;
    call_sp = 0;
    out_len = 0;
    stack[sp++] = input;

    uint32_t pc = start_pc;
    while (steps < max_steps && pc < code_len) {
        const Instr ins = code[pc++];
        steps++;

        switch (ins.op) {
            case OP_YIELD:
                if (sp > 0u && out_len < 128u) {
                    outputs[out_len++] = stack[sp - 1u];
                }
                if (!do_backtrack(pc)) return true;
                break;

            case OP_LOADK:
                stack[sp++] = consts[ins.arg];
                break;

            case OP_DUP:
                stack[sp] = stack[sp - 1u];
                sp++;
                break;

            case OP_DUP2:
                stack[sp] = stack[sp - 2u];
                sp++;
                break;

            case OP_POP:
                if (sp > 0u) sp--;
                break;

            case OP_SWAP:
                if (sp >= 2u) {
                    Jv tmp = stack[sp - 1u];
                    stack[sp - 1u] = stack[sp - 2u];
                    stack[sp - 2u] = tmp;
                }
                break;

            case OP_VAR_STORE:
                vars[ins.arg] = stack[--sp];
                break;

            case OP_VAR_LOAD:
                stack[sp++] = vars[ins.arg];
                break;

            case OP_ACC_STORE:
                acc[ins.arg] = stack[--sp];
                break;

            case OP_ACC_LOAD:
                stack[sp++] = acc[ins.arg];
                break;

            case OP_INDEX: {
                Jv key = stack[--sp];
                Jv target = stack[--sp];
                bool ok = false;
                Jv res = jv_null();
                if (key.kind == JV_STR) {
                    res = jv_get_key(target, key.s.data, key.s.len, ok);
                } else if (key.kind == JV_INT) {
                    res = jv_get_idx(target, key.i, ok);
                }
                if (!ok) {
                    if (ins.arg != 0) {
                        if (!do_backtrack(pc)) return true;
                        break;
                    }
                    return false;
                }
                stack[sp++] = res;
                break;
            }

            case OP_INDEX_K: {
                Jv key = consts[ins.arg];
                Jv target = stack[--sp];
                bool ok = false;
                Jv res = jv_null();
                if (key.kind == JV_STR) {
                    res = jv_get_key(target, key.s.data, key.s.len, ok);
                } else if (key.kind == JV_INT) {
                    res = jv_get_idx(target, key.i, ok);
                }
                if (!ok) {
                    if (ins.imm != 0) {
                        if (!do_backtrack(pc)) return true;
                        break;
                    }
                    return false;
                }
                stack[sp++] = res;
                break;
            }

            case OP_EACH: {
                Jv target = stack[--sp];
                if (target.kind == JV_ARR && target.arr->len > 0u) {
                    if (target.arr->len > 1u) {
                        push_fork(pc, sp, FK_EACH_ARR, target, 1, static_cast<int64_t>(target.arr->len));
                    }
                    stack[sp++] = target.arr->elems[0];
                } else if (target.kind == JV_OBJ && target.obj->len > 0u) {
                    if (target.obj->len > 1u) {
                        push_fork(pc, sp, FK_EACH_OBJ, target, 1, static_cast<int64_t>(target.obj->len));
                    }
                    stack[sp++] = *(target.obj->pairs[0].val);
                } else {
                    if (ins.arg != 0 || (target.kind == JV_ARR && target.arr->len == 0u) ||
                        (target.kind == JV_OBJ && target.obj->len == 0u)) {
                        if (!do_backtrack(pc)) return true;
                    } else {
                        return false;
                    }
                }
                break;
            }

            case OP_RANGE: {
                Jv hi = stack[--sp];
                Jv lo = stack[--sp];
                if (lo.kind != JV_INT || hi.kind != JV_INT || lo.i >= hi.i) {
                    if (!do_backtrack(pc)) return true;
                    break;
                }
                if (lo.i + 1 < hi.i) {
                    push_fork(pc, sp, FK_RANGE, jv_null(), lo.i + 1, hi.i);
                }
                stack[sp++] = jv_int(lo.i);
                break;
            }

            case OP_FORK:
                push_fork(static_cast<uint32_t>(ins.arg), sp, FK_ALT);
                break;

            case OP_BACKTRACK:
                if (!do_backtrack(pc)) return true;
                break;

            case OP_SELECT: {
                Jv cond = stack[--sp];
                if (!jv_truthy(cond)) {
                    if (!do_backtrack(pc)) return true;
                }
                break;
            }

            case OP_SUBEXP_BEGIN: {
                Jv inp = stack[sp - 1u];
                arr_stack[arr_sp++] = jv_arr_new(8u);
                push_fork(static_cast<uint32_t>(ins.arg), sp - 1u, FK_ALT);
                stack[sp - 1u] = inp;
                break;
            }

            case OP_SUBEXP_APPEND: {
                Jv val = stack[--sp];
                if (arr_sp > 0u) jv_arr_push(arr_stack[arr_sp - 1u], val);
                if (!do_backtrack(pc)) return true;
                break;
            }

            case OP_SUBEXP_END: {
                Jv res = (arr_sp > 0u) ? arr_stack[--arr_sp] : jv_arr_new(0u);
                stack[sp++] = res;
                break;
            }

            case OP_OBJ_NEW:
                stack[sp++] = jv_obj_new(4u);
                break;

            case OP_OBJ_SET_K: {
                Jv val = stack[--sp];
                Jv obj = stack[sp - 1u];
                const Jv& k = consts[ins.arg];
                if (k.kind == JV_STR) {
                    jv_obj_set(obj, k.s.data, k.s.len, val);
                }
                break;
            }

            case OP_ADD:
            case OP_SUB:
            case OP_MUL:
            case OP_DIV: {
                Jv b = stack[--sp];
                Jv a = stack[--sp];
                bool ok = false;
                Jv r = jv_null();
                if (ins.op == OP_ADD) r = jv_add(a, b, ok);
                else if (ins.op == OP_SUB) r = jv_sub(a, b, ok);
                else if (ins.op == OP_MUL) r = jv_mul(a, b, ok);
                else r = jv_div(a, b, ok);
                if (!ok) {
                    if (!do_backtrack(pc)) return true;
                    break;
                }
                stack[sp++] = r;
                break;
            }

            case OP_EQ:
            case OP_NEQ:
            case OP_LT:
            case OP_LE:
            case OP_GT:
            case OP_GE: {
                Jv b = stack[--sp];
                Jv a = stack[--sp];
                int c = jv_cmp(a, b);
                bool res = false;
                if (ins.op == OP_EQ) res = (c == 0);
                else if (ins.op == OP_NEQ) res = (c != 0);
                else if (ins.op == OP_LT) res = (c < 0);
                else if (ins.op == OP_LE) res = (c <= 0);
                else if (ins.op == OP_GT) res = (c > 0);
                else res = (c >= 0);
                stack[sp++] = jv_bool(res);
                break;
            }

            case OP_NOT: {
                Jv a = stack[--sp];
                stack[sp++] = jv_bool(!jv_truthy(a));
                break;
            }

            case OP_LENGTH: {
                Jv a = stack[--sp];
                stack[sp++] = jv_int(jv_length(a));
                break;
            }

            case OP_KEYS: {
                Jv a = stack[--sp];
                stack[sp++] = jv_keys(a);
                break;
            }

            case OP_TYPE: {
                Jv a = stack[--sp];
                const char* tname = "null";
                if (a.kind == JV_BOOL) tname = "boolean";
                else if (a.kind == JV_INT || a.kind == JV_NUM) tname = "number";
                else if (a.kind == JV_STR) tname = "string";
                else if (a.kind == JV_ARR) tname = "array";
                else if (a.kind == JV_OBJ) tname = "object";
                stack[sp++] = jv_str_c(tname);
                break;
            }

            case OP_HAS: {
                Jv k = stack[--sp];
                Jv obj = stack[--sp];
                stack[sp++] = jv_bool(jv_has(obj, k));
                break;
            }

            case OP_ALT_MARK:
                alt_hit[ins.arg & 15] = 1;
                break;

            case OP_ALT_TEST:
                if (alt_hit[ins.arg & 15] != 0) {
                    if (!do_backtrack(pc)) return true;
                }
                break;

            case OP_ALT_CLEAR:
                alt_hit[ins.arg & 15] = 0;
                break;

            case OP_CALL:
                if (call_sp < MAX_CALLS) {
                    call_ret[call_sp++] = pc;
                    pc = static_cast<uint32_t>(ins.arg);
                }
                break;

            case OP_RET:
                if (call_sp > 0u) {
                    pc = call_ret[--call_sp];
                } else {
                    if (!do_backtrack(pc)) return true;
                }
                break;
        }
    }
    return true;
}

uint64_t JqVM::hash_outputs(uint64_t seed) const {
    auto mix = [&](uint64_t x) {
        seed ^= x;
        seed *= 1099511628211ULL;
    };
    mix(out_len);
    mix(steps);
    mix(backtracks);
    for (uint32_t i = 0; i < out_len; ++i) {
        seed = jv_hash(outputs[i], seed);
    }
    return seed;
}

} // namespace jqvm
