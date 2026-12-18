#include "wasm_vm.h"
#include <string.h>

static uint32_t read_u32_imm(const uint8_t *code, uint32_t *pc) {
    uint32_t res = 0;
    uint32_t shift = 0;
    for (uint32_t i = 0; i < 5; i++) {
        uint8_t b = code[(*pc)++];
        res |= (uint32_t)(b & 0x7Fu) << shift;
        if ((b & 0x80u) == 0) break;
        shift += 7;
    }
    return res;
}

static int32_t read_i32_imm(const uint8_t *code, uint32_t *pc) {
    uint32_t res = 0;
    uint32_t shift = 0;
    uint8_t b = 0;
    for (uint32_t i = 0; i < 5; i++) {
        b = code[(*pc)++];
        res |= (uint32_t)(b & 0x7Fu) << shift;
        shift += 7;
        if ((b & 0x80u) == 0) {
            if (shift < 32 && (b & 0x40u)) res |= (~0u) << shift;
            break;
        }
    }
    return (int32_t)res;
}

static int64_t read_i64_imm(const uint8_t *code, uint32_t *pc) {
    uint64_t res = 0;
    uint32_t shift = 0;
    uint8_t b = 0;
    for (uint32_t i = 0; i < 10; i++) {
        b = code[(*pc)++];
        res |= (uint64_t)(b & 0x7Fu) << shift;
        shift += 7;
        if ((b & 0x80u) == 0) {
            if (shift < 64 && (b & 0x40u)) res |= (~0ULL) << shift;
            break;
        }
    }
    return (int64_t)res;
}

static const JumpEntry *find_jump(const WasmFunc *fn, uint32_t op_pc) {
    uint32_t lo = 0, hi = fn->njumps;
    while (lo < hi) {
        uint32_t mid = (lo + hi) >> 1;
        if (fn->jumps[mid].op_pc == op_pc) return &fn->jumps[mid];
        if (fn->jumps[mid].op_pc < op_pc) lo = mid + 1;
        else hi = mid;
    }
    return NULL;
}

static bool push_val(WasmVM *vm, WasmVal v) {
    if (vm->vsp >= VM_VAL_STACK) {
        vm->trap = TRAP_STACK_OVERFLOW;
        return false;
    }
    vm->vals[vm->vsp++] = v;
    return true;
}

static WasmVal pop_val(WasmVM *vm) {
    if (vm->vsp == 0) {
        vm->trap = TRAP_STACK_OVERFLOW;
        WasmVal z = { VAL_I32, { 0 } };
        return z;
    }
    return vm->vals[--vm->vsp];
}

static WasmVal make_i32(int32_t v) {
    WasmVal w;
    w.type = VAL_I32;
    w.u.i64 = 0;
    w.u.i32 = v;
    return w;
}

static WasmVal make_i64(int64_t v) {
    WasmVal w;
    w.type = VAL_I64;
    w.u.i64 = v;
    return w;
}

static bool push_call(WasmVM *vm, uint32_t func_idx) {
    if (vm->csp >= VM_CALL_STACK) {
        vm->trap = TRAP_CALL_DEPTH;
        return false;
    }
    const WasmFunc *fn = &vm->mod->funcs[func_idx];
    const FuncType *ft = &vm->mod->types[fn->type_idx];
    uint32_t total_locals = ft->nparams + fn->nlocals;

    if (vm->vsp < ft->nparams || vm->loc_sp + total_locals > VM_LOCAL_STACK || vm->lsp >= VM_LBL_STACK) {
        vm->trap = TRAP_STACK_OVERFLOW;
        return false;
    }

    uint32_t loc_base = vm->loc_sp;
    vm->loc_sp += total_locals;
    for (int32_t i = (int32_t)ft->nparams - 1; i >= 0; i--) {
        vm->locals[loc_base + (uint32_t)i] = vm->vals[--vm->vsp];
    }
    for (uint32_t i = 0; i < fn->nlocals; i++) {
        WasmVal z;
        z.type = (WasmValType)fn->local_types[i];
        z.u.i64 = 0;
        vm->locals[loc_base + ft->nparams + i] = z;
    }

    CallFrame *cf = &vm->frames[vm->csp++];
    cf->func_idx = func_idx;
    cf->pc = 0;
    cf->locals_base = loc_base;
    cf->lbl_base = vm->lsp;
    cf->val_base = vm->vsp;
    cf->ret_arity = (uint8_t)ft->nresults;

    ControlLabel *lbl = &vm->lbls[vm->lsp++];
    lbl->kind = BLK_FUNC;
    lbl->arity = (uint8_t)ft->nresults;
    lbl->val_height = vm->vsp;
    lbl->cont_pc = fn->code_len;
    lbl->end_pc = fn->code_len > 0 ? fn->code_len - 1 : 0;

    vm->call_count++;
    return true;
}

static void do_return(WasmVM *vm) {
    CallFrame *cf = &vm->frames[--vm->csp];
    if (cf->ret_arity > 0) {
        WasmVal ret = vm->vals[vm->vsp - 1];
        vm->vsp = cf->val_base;
        vm->vals[vm->vsp++] = ret;
    } else {
        vm->vsp = cf->val_base;
    }
    vm->lsp = cf->lbl_base;
    vm->loc_sp = cf->locals_base;
}

static void do_branch(WasmVM *vm, CallFrame *cf, uint32_t depth) {
    uint32_t target_idx = vm->lsp - 1 - depth;
    ControlLabel lbl = vm->lbls[target_idx];

    if (lbl.kind == BLK_FUNC) {
        do_return(vm);
        return;
    }

    if (lbl.arity > 0) {
        WasmVal top = vm->vals[vm->vsp - 1];
        vm->vsp = lbl.val_height;
        vm->vals[vm->vsp++] = top;
    } else {
        vm->vsp = lbl.val_height;
    }

    if (lbl.kind == BLK_LOOP) {
        vm->lsp = target_idx + 1;
        cf->pc = lbl.cont_pc;
    } else {
        vm->lsp = target_idx;
        cf->pc = lbl.end_pc + 1;
    }
}

static bool check_mem(WasmVM *vm, uint32_t base, uint32_t offset, uint32_t size, uint32_t *out_ea) {
    uint64_t ea = (uint64_t)base + (uint64_t)offset;
    if (!vm->mod->mem.present || ea + size > vm->mod->mem.byte_len) {
        vm->trap = TRAP_OOB_MEMORY;
        return false;
    }
    vm->mem_ops++;
    *out_ea = (uint32_t)ea;
    return true;
}

static bool types_equal(const FuncType *a, const FuncType *b) {
    if (a->nparams != b->nparams || a->nresults != b->nresults) return false;
    for (uint32_t i = 0; i < a->nparams; i++) {
        if (a->params[i] != b->params[i]) return false;
    }
    for (uint32_t i = 0; i < a->nresults; i++) {
        if (a->results[i] != b->results[i]) return false;
    }
    return true;
}

static uint32_t rotl32(uint32_t x, uint32_t k) {
    k &= 31u;
    return k == 0 ? x : (x << k) | (x >> (32u - k));
}

static uint32_t rotr32(uint32_t x, uint32_t k) {
    k &= 31u;
    return k == 0 ? x : (x >> k) | (x << (32u - k));
}

static uint64_t rotl64(uint64_t x, uint32_t k) {
    k &= 63u;
    return k == 0 ? x : (x << k) | (x >> (64u - k));
}

static uint64_t rotr64(uint64_t x, uint32_t k) {
    k &= 63u;
    return k == 0 ? x : (x >> k) | (x << (64u - k));
}

void wasm_vm_init(WasmVM *vm, WasmModule *mod) {
    memset(vm, 0, sizeof(*vm));
    vm->mod = mod;
}

bool wasm_vm_invoke(WasmVM *vm, const char *export_name, const WasmVal *args, uint32_t nargs, WasmVal *out_ret, uint64_t max_steps) {
    int32_t target_func = -1;
    for (uint32_t i = 0; i < vm->mod->nexports; i++) {
        if (vm->mod->exports[i].kind == 0 && strcmp(vm->mod->exports[i].name, export_name) == 0) {
            target_func = (int32_t)vm->mod->exports[i].idx;
            break;
        }
    }
    if (target_func < 0) {
        vm->trap = TRAP_DECODE_ERROR;
        return false;
    }

    vm->vsp = 0;
    vm->lsp = 0;
    vm->csp = 0;
    vm->loc_sp = 0;
    vm->trap = TRAP_NONE;

    for (uint32_t i = 0; i < nargs; i++) {
        if (!push_val(vm, args[i])) return false;
    }
    if (!push_call(vm, (uint32_t)target_func)) return false;

    uint64_t inv_steps = 0;
    while (vm->csp > 0) {
        if (inv_steps >= max_steps) {
            vm->trap = TRAP_STEP_LIMIT;
            return false;
        }
        inv_steps++;
        CallFrame *cf = &vm->frames[vm->csp - 1];
        const WasmFunc *fn = &vm->mod->funcs[cf->func_idx];
        const uint8_t *code = fn->code;
        uint32_t op_pc = cf->pc;
        uint8_t op = code[cf->pc++];
        vm->steps++;

        switch (op) {
            case 0x00: // unreachable
                vm->trap = TRAP_UNREACHABLE;
                return false;
            case 0x01: // nop
                break;
            case 0x02: { // block
                (void)code[cf->pc++]; // blocktype
                const JumpEntry *je = find_jump(fn, op_pc);
                if (!je || vm->lsp >= VM_LBL_STACK) { vm->trap = TRAP_STACK_OVERFLOW; return false; }
                ControlLabel *lbl = &vm->lbls[vm->lsp++];
                lbl->kind = BLK_BLOCK;
                lbl->arity = je->arity;
                lbl->val_height = vm->vsp;
                lbl->cont_pc = je->end_pc + 1;
                lbl->end_pc = je->end_pc;
                break;
            }
            case 0x03: { // loop
                (void)code[cf->pc++];
                const JumpEntry *je = find_jump(fn, op_pc);
                if (!je || vm->lsp >= VM_LBL_STACK) { vm->trap = TRAP_STACK_OVERFLOW; return false; }
                ControlLabel *lbl = &vm->lbls[vm->lsp++];
                lbl->kind = BLK_LOOP;
                lbl->arity = 0; // loop branch arity is 0 in Wasm 1.0 MVP
                lbl->val_height = vm->vsp;
                lbl->cont_pc = cf->pc;
                lbl->end_pc = je->end_pc;
                break;
            }
            case 0x04: { // if
                (void)code[cf->pc++];
                const JumpEntry *je = find_jump(fn, op_pc);
                if (!je) { vm->trap = TRAP_DECODE_ERROR; return false; }
                int32_t cond = pop_val(vm).u.i32;
                if (vm->trap) return false;
                if (cond != 0) {
                    if (vm->lsp >= VM_LBL_STACK) { vm->trap = TRAP_STACK_OVERFLOW; return false; }
                    ControlLabel *lbl = &vm->lbls[vm->lsp++];
                    lbl->kind = BLK_IF;
                    lbl->arity = je->arity;
                    lbl->val_height = vm->vsp;
                    lbl->cont_pc = je->end_pc + 1;
                    lbl->end_pc = je->end_pc;
                } else if (je->else_pc != 0) {
                    if (vm->lsp >= VM_LBL_STACK) { vm->trap = TRAP_STACK_OVERFLOW; return false; }
                    ControlLabel *lbl = &vm->lbls[vm->lsp++];
                    lbl->kind = BLK_IF;
                    lbl->arity = je->arity;
                    lbl->val_height = vm->vsp;
                    lbl->cont_pc = je->end_pc + 1;
                    lbl->end_pc = je->end_pc;
                    cf->pc = je->else_pc + 1;
                } else {
                    cf->pc = je->end_pc + 1;
                }
                break;
            }
            case 0x05: { // else (reached at end of then-branch)
                ControlLabel lbl = vm->lbls[--vm->lsp];
                cf->pc = lbl.end_pc + 1;
                break;
            }
            case 0x0B: { // end
                vm->lsp--;
                if (vm->lsp == cf->lbl_base) {
                    do_return(vm);
                }
                break;
            }
            case 0x0C: { // br
                uint32_t d = read_u32_imm(code, &cf->pc);
                do_branch(vm, cf, d);
                break;
            }
            case 0x0D: { // br_if
                uint32_t d = read_u32_imm(code, &cf->pc);
                int32_t cond = pop_val(vm).u.i32;
                if (vm->trap) return false;
                if (cond != 0) do_branch(vm, cf, d);
                break;
            }
            case 0x0E: { // br_table
                uint32_t cnt = read_u32_imm(code, &cf->pc);
                uint32_t idx = (uint32_t)pop_val(vm).u.i32;
                if (vm->trap) return false;
                uint32_t target_d = 0;
                for (uint32_t i = 0; i <= cnt; i++) {
                    uint32_t d = read_u32_imm(code, &cf->pc);
                    if (i == idx || (i == cnt && idx >= cnt)) target_d = d;
                }
                do_branch(vm, cf, target_d);
                break;
            }
            case 0x0F: // return
                do_return(vm);
                break;
            case 0x10: { // call
                uint32_t fidx = read_u32_imm(code, &cf->pc);
                if (!push_call(vm, fidx)) return false;
                break;
            }
            case 0x11: { // call_indirect
                uint32_t tidx = read_u32_imm(code, &cf->pc);
                (void)code[cf->pc++]; // table 0
                uint32_t elem_idx = (uint32_t)pop_val(vm).u.i32;
                if (vm->trap) return false;
                if (!vm->mod->table.present || elem_idx >= vm->mod->table.size) {
                    vm->trap = TRAP_INDIRECT_OOB;
                    return false;
                }
                int32_t fidx = vm->mod->table.elems[elem_idx];
                if (fidx < 0) {
                    vm->trap = TRAP_INDIRECT_UNINIT;
                    return false;
                }
                const FuncType *expected = &vm->mod->types[tidx];
                const FuncType *actual = &vm->mod->types[vm->mod->funcs[fidx].type_idx];
                if (!types_equal(expected, actual)) {
                    vm->trap = TRAP_INDIRECT_TYPE;
                    return false;
                }
                if (!push_call(vm, (uint32_t)fidx)) return false;
                break;
            }
            case 0x1A: // drop
                (void)pop_val(vm);
                if (vm->trap) return false;
                break;
            case 0x1B: { // select
                int32_t c = pop_val(vm).u.i32;
                WasmVal v2 = pop_val(vm);
                WasmVal v1 = pop_val(vm);
                if (vm->trap) return false;
                if (!push_val(vm, c != 0 ? v1 : v2)) return false;
                break;
            }
            case 0x20: { // local.get
                uint32_t idx = read_u32_imm(code, &cf->pc);
                if (!push_val(vm, vm->locals[cf->locals_base + idx])) return false;
                break;
            }
            case 0x21: { // local.set
                uint32_t idx = read_u32_imm(code, &cf->pc);
                vm->locals[cf->locals_base + idx] = pop_val(vm);
                if (vm->trap) return false;
                break;
            }
            case 0x22: { // local.tee
                uint32_t idx = read_u32_imm(code, &cf->pc);
                vm->locals[cf->locals_base + idx] = vm->vals[vm->vsp - 1];
                break;
            }
            case 0x23: { // global.get
                uint32_t idx = read_u32_imm(code, &cf->pc);
                if (!push_val(vm, vm->mod->globals[idx].val)) return false;
                break;
            }
            case 0x24: { // global.set
                uint32_t idx = read_u32_imm(code, &cf->pc);
                vm->mod->globals[idx].val = pop_val(vm);
                if (vm->trap) return false;
                break;
            }

            // Memory load/store
            case 0x28: { // i32.load
                (void)read_u32_imm(code, &cf->pc);
                uint32_t off = read_u32_imm(code, &cf->pc);
                uint32_t base = pop_val(vm).u.u32;
                uint32_t ea;
                if (!check_mem(vm, base, off, 4, &ea)) return false;
                int32_t v;
                memcpy(&v, vm->mod->mem.data + ea, 4);
                if (!push_val(vm, make_i32(v))) return false;
                break;
            }
            case 0x29: { // i64.load
                (void)read_u32_imm(code, &cf->pc);
                uint32_t off = read_u32_imm(code, &cf->pc);
                uint32_t base = pop_val(vm).u.u32;
                uint32_t ea;
                if (!check_mem(vm, base, off, 8, &ea)) return false;
                int64_t v;
                memcpy(&v, vm->mod->mem.data + ea, 8);
                if (!push_val(vm, make_i64(v))) return false;
                break;
            }
            case 0x2C: { // i32.load8_s
                (void)read_u32_imm(code, &cf->pc);
                uint32_t off = read_u32_imm(code, &cf->pc);
                uint32_t base = pop_val(vm).u.u32;
                uint32_t ea;
                if (!check_mem(vm, base, off, 1, &ea)) return false;
                if (!push_val(vm, make_i32((int8_t)vm->mod->mem.data[ea]))) return false;
                break;
            }
            case 0x2D: { // i32.load8_u
                (void)read_u32_imm(code, &cf->pc);
                uint32_t off = read_u32_imm(code, &cf->pc);
                uint32_t base = pop_val(vm).u.u32;
                uint32_t ea;
                if (!check_mem(vm, base, off, 1, &ea)) return false;
                if (!push_val(vm, make_i32((int32_t)vm->mod->mem.data[ea]))) return false;
                break;
            }
            case 0x36: { // i32.store
                (void)read_u32_imm(code, &cf->pc);
                uint32_t off = read_u32_imm(code, &cf->pc);
                int32_t val = pop_val(vm).u.i32;
                uint32_t base = pop_val(vm).u.u32;
                uint32_t ea;
                if (!check_mem(vm, base, off, 4, &ea)) return false;
                memcpy(vm->mod->mem.data + ea, &val, 4);
                break;
            }
            case 0x37: { // i64.store
                (void)read_u32_imm(code, &cf->pc);
                uint32_t off = read_u32_imm(code, &cf->pc);
                int64_t val = pop_val(vm).u.i64;
                uint32_t base = pop_val(vm).u.u32;
                uint32_t ea;
                if (!check_mem(vm, base, off, 8, &ea)) return false;
                memcpy(vm->mod->mem.data + ea, &val, 8);
                break;
            }
            case 0x3A: { // i32.store8
                (void)read_u32_imm(code, &cf->pc);
                uint32_t off = read_u32_imm(code, &cf->pc);
                int32_t val = pop_val(vm).u.i32;
                uint32_t base = pop_val(vm).u.u32;
                uint32_t ea;
                if (!check_mem(vm, base, off, 1, &ea)) return false;
                vm->mod->mem.data[ea] = (uint8_t)(val & 0xFF);
                break;
            }
            case 0x3F: { // memory.size
                (void)code[cf->pc++];
                if (!push_val(vm, make_i32((int32_t)vm->mod->mem.pages))) return false;
                break;
            }
            case 0x40: { // memory.grow
                (void)code[cf->pc++];
                int32_t delta = pop_val(vm).u.i32;
                uint32_t old_pages = vm->mod->mem.pages;
                if (delta < 0 || old_pages + (uint32_t)delta > vm->mod->mem.max_pages) {
                    if (!push_val(vm, make_i32(-1))) return false;
                } else if (delta == 0) {
                    if (!push_val(vm, make_i32((int32_t)old_pages))) return false;
                } else {
                    uint32_t new_pages = old_pages + (uint32_t)delta;
                    uint32_t new_bytes = new_pages * WASM_PAGE_SIZE;
                    uint8_t *nd = (uint8_t *)glorp_realloc(vm->mod->mem.data, new_bytes);
                    if (!nd) {
                        if (!push_val(vm, make_i32(-1))) return false;
                    } else {
                        memset(nd + vm->mod->mem.byte_len, 0, new_bytes - vm->mod->mem.byte_len);
                        vm->mod->mem.data = nd;
                        vm->mod->mem.pages = new_pages;
                        vm->mod->mem.byte_len = new_bytes;
                        if (!push_val(vm, make_i32((int32_t)old_pages))) return false;
                    }
                }
                break;
            }

            // Constants
            case 0x41: {
                int32_t v = read_i32_imm(code, &cf->pc);
                if (!push_val(vm, make_i32(v))) return false;
                break;
            }
            case 0x42: {
                int64_t v = read_i64_imm(code, &cf->pc);
                if (!push_val(vm, make_i64(v))) return false;
                break;
            }

            // i32 comparisons
            case 0x45: { int32_t a = pop_val(vm).u.i32; if (!push_val(vm, make_i32(a == 0))) return false; break; }
            case 0x46: { int32_t b = pop_val(vm).u.i32, a = pop_val(vm).u.i32; if (!push_val(vm, make_i32(a == b))) return false; break; }
            case 0x47: { int32_t b = pop_val(vm).u.i32, a = pop_val(vm).u.i32; if (!push_val(vm, make_i32(a != b))) return false; break; }
            case 0x48: { int32_t b = pop_val(vm).u.i32, a = pop_val(vm).u.i32; if (!push_val(vm, make_i32(a < b))) return false; break; }
            case 0x49: { uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32; if (!push_val(vm, make_i32(a < b))) return false; break; }
            case 0x4A: { int32_t b = pop_val(vm).u.i32, a = pop_val(vm).u.i32; if (!push_val(vm, make_i32(a > b))) return false; break; }
            case 0x4B: { uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32; if (!push_val(vm, make_i32(a > b))) return false; break; }
            case 0x4C: { int32_t b = pop_val(vm).u.i32, a = pop_val(vm).u.i32; if (!push_val(vm, make_i32(a <= b))) return false; break; }
            case 0x4D: { uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32; if (!push_val(vm, make_i32(a <= b))) return false; break; }
            case 0x4E: { int32_t b = pop_val(vm).u.i32, a = pop_val(vm).u.i32; if (!push_val(vm, make_i32(a >= b))) return false; break; }
            case 0x4F: { uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32; if (!push_val(vm, make_i32(a >= b))) return false; break; }

            // i64 comparisons
            case 0x50: { int64_t a = pop_val(vm).u.i64; if (!push_val(vm, make_i32(a == 0))) return false; break; }
            case 0x51: { int64_t b = pop_val(vm).u.i64, a = pop_val(vm).u.i64; if (!push_val(vm, make_i32(a == b))) return false; break; }
            case 0x52: { int64_t b = pop_val(vm).u.i64, a = pop_val(vm).u.i64; if (!push_val(vm, make_i32(a != b))) return false; break; }
            case 0x53: { int64_t b = pop_val(vm).u.i64, a = pop_val(vm).u.i64; if (!push_val(vm, make_i32(a < b))) return false; break; }
            case 0x54: { uint64_t b = pop_val(vm).u.u64, a = pop_val(vm).u.u64; if (!push_val(vm, make_i32(a < b))) return false; break; }
            case 0x55: { int64_t b = pop_val(vm).u.i64, a = pop_val(vm).u.i64; if (!push_val(vm, make_i32(a > b))) return false; break; }
            case 0x59: { int64_t b = pop_val(vm).u.i64, a = pop_val(vm).u.i64; if (!push_val(vm, make_i32(a >= b))) return false; break; }

            // i32 arithmetic & bitops
            case 0x67: { uint32_t a = pop_val(vm).u.u32; if (!push_val(vm, make_i32(a == 0 ? 32 : __builtin_clz(a)))) return false; break; }
            case 0x68: { uint32_t a = pop_val(vm).u.u32; if (!push_val(vm, make_i32(a == 0 ? 32 : __builtin_ctz(a)))) return false; break; }
            case 0x69: { uint32_t a = pop_val(vm).u.u32; if (!push_val(vm, make_i32(__builtin_popcount(a)))) return false; break; }
            case 0x6A: { uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32; if (!push_val(vm, make_i32((int32_t)(a + b)))) return false; break; }
            case 0x6B: { uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32; if (!push_val(vm, make_i32((int32_t)(a - b)))) return false; break; }
            case 0x6C: { uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32; if (!push_val(vm, make_i32((int32_t)(a * b)))) return false; break; }
            case 0x6D: {
                int32_t b = pop_val(vm).u.i32, a = pop_val(vm).u.i32;
                if (b == 0) { vm->trap = TRAP_DIV_ZERO; return false; }
                if (a == INT32_MIN && b == -1) { vm->trap = TRAP_INT_OVERFLOW; return false; }
                if (!push_val(vm, make_i32(a / b))) return false;
                break;
            }
            case 0x6E: {
                uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32;
                if (b == 0) { vm->trap = TRAP_DIV_ZERO; return false; }
                if (!push_val(vm, make_i32((int32_t)(a / b)))) return false;
                break;
            }
            case 0x6F: {
                int32_t b = pop_val(vm).u.i32, a = pop_val(vm).u.i32;
                if (b == 0) { vm->trap = TRAP_DIV_ZERO; return false; }
                int32_t r = (a == INT32_MIN && b == -1) ? 0 : (a % b);
                if (!push_val(vm, make_i32(r))) return false;
                break;
            }
            case 0x70: {
                uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32;
                if (b == 0) { vm->trap = TRAP_DIV_ZERO; return false; }
                if (!push_val(vm, make_i32((int32_t)(a % b)))) return false;
                break;
            }
            case 0x71: { uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32; if (!push_val(vm, make_i32((int32_t)(a & b)))) return false; break; }
            case 0x72: { uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32; if (!push_val(vm, make_i32((int32_t)(a | b)))) return false; break; }
            case 0x73: { uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32; if (!push_val(vm, make_i32((int32_t)(a ^ b)))) return false; break; }
            case 0x74: { uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32; if (!push_val(vm, make_i32((int32_t)(a << (b & 31u))))) return false; break; }
            case 0x75: { int32_t b = pop_val(vm).u.i32, a = pop_val(vm).u.i32; if (!push_val(vm, make_i32(a >> ((uint32_t)b & 31u)))) return false; break; }
            case 0x76: { uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32; if (!push_val(vm, make_i32((int32_t)(a >> (b & 31u))))) return false; break; }
            case 0x77: { uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32; if (!push_val(vm, make_i32((int32_t)rotl32(a, b)))) return false; break; }
            case 0x78: { uint32_t b = pop_val(vm).u.u32, a = pop_val(vm).u.u32; if (!push_val(vm, make_i32((int32_t)rotr32(a, b)))) return false; break; }

            // i64 arithmetic & bitops
            case 0x79: { uint64_t a = pop_val(vm).u.u64; if (!push_val(vm, make_i64(a == 0 ? 64 : __builtin_clzll(a)))) return false; break; }
            case 0x7A: { uint64_t a = pop_val(vm).u.u64; if (!push_val(vm, make_i64(a == 0 ? 64 : __builtin_ctzll(a)))) return false; break; }
            case 0x7B: { uint64_t a = pop_val(vm).u.u64; if (!push_val(vm, make_i64(__builtin_popcountll(a)))) return false; break; }
            case 0x7C: { uint64_t b = pop_val(vm).u.u64, a = pop_val(vm).u.u64; if (!push_val(vm, make_i64((int64_t)(a + b)))) return false; break; }
            case 0x7D: { uint64_t b = pop_val(vm).u.u64, a = pop_val(vm).u.u64; if (!push_val(vm, make_i64((int64_t)(a - b)))) return false; break; }
            case 0x7E: { uint64_t b = pop_val(vm).u.u64, a = pop_val(vm).u.u64; if (!push_val(vm, make_i64((int64_t)(a * b)))) return false; break; }
            case 0x83: { uint64_t b = pop_val(vm).u.u64, a = pop_val(vm).u.u64; if (!push_val(vm, make_i64((int64_t)(a & b)))) return false; break; }
            case 0x84: { uint64_t b = pop_val(vm).u.u64, a = pop_val(vm).u.u64; if (!push_val(vm, make_i64((int64_t)(a | b)))) return false; break; }
            case 0x85: { uint64_t b = pop_val(vm).u.u64, a = pop_val(vm).u.u64; if (!push_val(vm, make_i64((int64_t)(a ^ b)))) return false; break; }
            case 0x86: { uint64_t b = pop_val(vm).u.u64, a = pop_val(vm).u.u64; if (!push_val(vm, make_i64((int64_t)(a << (b & 63u))))) return false; break; }
            case 0x88: { uint64_t b = pop_val(vm).u.u64, a = pop_val(vm).u.u64; if (!push_val(vm, make_i64((int64_t)(a >> (b & 63u))))) return false; break; }
            case 0x89: { uint64_t b = pop_val(vm).u.u64, a = pop_val(vm).u.u64; if (!push_val(vm, make_i64((int64_t)rotl64(a, (uint32_t)b)))) return false; break; }
            case 0x8A: { uint64_t b = pop_val(vm).u.u64, a = pop_val(vm).u.u64; if (!push_val(vm, make_i64((int64_t)rotr64(a, (uint32_t)b)))) return false; break; }

            // Conversions
            case 0xA7: { uint64_t a = pop_val(vm).u.u64; if (!push_val(vm, make_i32((int32_t)(uint32_t)a))) return false; break; }
            case 0xAC: { int32_t a = pop_val(vm).u.i32; if (!push_val(vm, make_i64((int64_t)a))) return false; break; }
            case 0xAD: { uint32_t a = pop_val(vm).u.u32; if (!push_val(vm, make_i64((int64_t)(uint64_t)a))) return false; break; }

            default:
                vm->trap = TRAP_DECODE_ERROR;
                return false;
        }
    }

    if (out_ret && vm->vsp > 0) {
        *out_ret = vm->vals[vm->vsp - 1];
    }
    return true;
}
