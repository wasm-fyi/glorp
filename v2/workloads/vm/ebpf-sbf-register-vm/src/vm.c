#include "vm.h"
#include <string.h>

static inline uint16_t bswap16(uint16_t x) {
    return (uint16_t)((x >> 8) | (x << 8));
}
static inline uint32_t bswap32(uint32_t x) {
    return ((x & 0x000000FFu) << 24) | ((x & 0x0000FF00u) << 8)
         | ((x & 0x00FF0000u) >> 8)  | ((x & 0xFF000000u) >> 24);
}
static inline uint64_t bswap64(uint64_t x) {
    return ((uint64_t)bswap32((uint32_t)x) << 32) | (uint64_t)bswap32((uint32_t)(x >> 32));
}

void sbf_vm_init(SbfVm *vm, uint64_t cu_budget) {
    memset(vm->r, 0, sizeof(vm->r));
    memset(vm->frames, 0, sizeof(vm->frames));
    vm->call_depth = 0;
    vm->pc = 0;
    vm->cu_budget = cu_budget;
    vm->cu_used = 0;
    vm->insn_executed = 0;
    vm->trap = SBF_OK;
    sbf_mem_init(&vm->mem);
    sbf_syscalls_init(&vm->sys);

    /* Initial SBF calling convention: r1 = INPUT segment base, r10 = top of Frame 0 stack */
    vm->r[1]  = SBF_MM_INPUT_START;
    vm->r[10] = SBF_MM_STACK_START + SBF_STACK_FRAME_SIZE;
}

__attribute__((noinline))
SbfExecRet sbf_vm_run(SbfVm *vm, const SbfInsn *prog, uint32_t n_insns) {
    SbfExecRet out = { 0, 0, SBF_OK };
    uint64_t *r = vm->r;

    while (1) {
        if (vm->pc >= n_insns) {
            vm->trap = SBF_ERR_INVALID_PC;
            break;
        }
        if (vm->cu_used >= vm->cu_budget) {
            vm->trap = SBF_ERR_CU_EXCEEDED;
            break;
        }

        SbfInsn insn = prog[vm->pc++];
        vm->cu_used++;
        vm->insn_executed++;

        uint8_t cls = insn.opcode & 0x07u;
        uint8_t dst = sbf_dst(insn);
        uint8_t src = sbf_src(insn);
        uint8_t op  = insn.opcode & 0xF0u;
        uint8_t src_mode = insn.opcode & 0x08u;

        switch (cls) {
            case BPF_LD: {
                /* LDDW: 64-bit immediate across two instruction slots */
                if (vm->pc >= n_insns) {
                    vm->trap = SBF_ERR_INVALID_PC;
                    goto done;
                }
                SbfInsn next = prog[vm->pc++];
                uint64_t lo = (uint64_t)(uint32_t)insn.imm;
                uint64_t hi = (uint64_t)(uint32_t)next.imm;
                r[dst] = lo | (hi << 32);
                break;
            }

            case BPF_LDX: {
                uint32_t w = (insn.opcode == OP_LDXB) ? 1u :
                             (insn.opcode == OP_LDXH) ? 2u :
                             (insn.opcode == OP_LDXW) ? 4u : 8u;
                uint64_t addr = r[src] + (uint64_t)(int64_t)insn.off;
                SbfLoadRet lr = sbf_mem_load(&vm->mem, addr, w);
                if (lr.err != SBF_OK) {
                    vm->trap = (SbfError)lr.err;
                    goto done;
                }
                r[dst] = lr.val;
                break;
            }

            case BPF_ST: {
                uint32_t w = (insn.opcode == OP_STB) ? 1u :
                             (insn.opcode == OP_STH) ? 2u :
                             (insn.opcode == OP_STW) ? 4u : 8u;
                uint64_t addr = r[dst] + (uint64_t)(int64_t)insn.off;
                uint32_t err = sbf_mem_store(&vm->mem, addr, w, (uint64_t)(int64_t)insn.imm);
                if (err != SBF_OK) {
                    vm->trap = (SbfError)err;
                    goto done;
                }
                break;
            }

            case BPF_STX: {
                uint32_t w = (insn.opcode == OP_STXB) ? 1u :
                             (insn.opcode == OP_STXH) ? 2u :
                             (insn.opcode == OP_STXW) ? 4u : 8u;
                uint64_t addr = r[dst] + (uint64_t)(int64_t)insn.off;
                uint32_t err = sbf_mem_store(&vm->mem, addr, w, r[src]);
                if (err != SBF_OK) {
                    vm->trap = (SbfError)err;
                    goto done;
                }
                break;
            }

            case BPF_ALU64: {
                uint64_t rhs = (src_mode == BPF_X) ? r[src] : (uint64_t)(int64_t)insn.imm;
                switch (op) {
                    case BPF_ADD:  r[dst] += rhs; break;
                    case BPF_SUB:  r[dst] -= rhs; break;
                    case BPF_MUL:  r[dst] *= rhs; break;
                    case BPF_DIV:
                        if (rhs == 0) { vm->trap = SBF_ERR_DIV_BY_ZERO; goto done; }
                        r[dst] /= rhs;
                        break;
                    case BPF_SDIV:
                        if (rhs == 0) { vm->trap = SBF_ERR_DIV_BY_ZERO; goto done; }
                        if ((int64_t)r[dst] == INT64_MIN && (int64_t)rhs == -1) {
                            r[dst] = (uint64_t)INT64_MIN;
                        } else {
                            r[dst] = (uint64_t)((int64_t)r[dst] / (int64_t)rhs);
                        }
                        break;
                    case BPF_OR:   r[dst] |= rhs; break;
                    case BPF_AND:  r[dst] &= rhs; break;
                    case BPF_LSH:  r[dst] <<= (rhs & 63u); break;
                    case BPF_RSH:  r[dst] >>= (rhs & 63u); break;
                    case BPF_NEG:  r[dst] = (uint64_t)(-(int64_t)r[dst]); break;
                    case BPF_MOD:
                        if (rhs == 0) { vm->trap = SBF_ERR_DIV_BY_ZERO; goto done; }
                        r[dst] %= rhs;
                        break;
                    case BPF_XOR:  r[dst] ^= rhs; break;
                    case BPF_MOV:  r[dst] = rhs; break;
                    case BPF_ARSH: r[dst] = (uint64_t)((int64_t)r[dst] >> (rhs & 63u)); break;
                    default: vm->trap = SBF_ERR_VERIFY_OPCODE; goto done;
                }
                break;
            }

            case BPF_ALU: {
                uint32_t lhs = (uint32_t)r[dst];
                uint32_t rhs = (src_mode == BPF_X) ? (uint32_t)r[src] : (uint32_t)insn.imm;
                switch (op) {
                    case BPF_ADD:  r[dst] = (uint64_t)(uint32_t)(lhs + rhs); break;
                    case BPF_SUB:  r[dst] = (uint64_t)(uint32_t)(lhs - rhs); break;
                    case BPF_MUL:  r[dst] = (uint64_t)(uint32_t)(lhs * rhs); break;
                    case BPF_DIV:
                        if (rhs == 0) { vm->trap = SBF_ERR_DIV_BY_ZERO; goto done; }
                        r[dst] = (uint64_t)(uint32_t)(lhs / rhs);
                        break;
                    case BPF_OR:   r[dst] = (uint64_t)(uint32_t)(lhs | rhs); break;
                    case BPF_AND:  r[dst] = (uint64_t)(uint32_t)(lhs & rhs); break;
                    case BPF_LSH:  r[dst] = (uint64_t)(uint32_t)(lhs << (rhs & 31u)); break;
                    case BPF_RSH:  r[dst] = (uint64_t)(uint32_t)(lhs >> (rhs & 31u)); break;
                    case BPF_NEG:  r[dst] = (uint64_t)(uint32_t)(-(int32_t)lhs); break;
                    case BPF_MOD:
                        if (rhs == 0) { vm->trap = SBF_ERR_DIV_BY_ZERO; goto done; }
                        r[dst] = (uint64_t)(uint32_t)(lhs % rhs);
                        break;
                    case BPF_XOR:  r[dst] = (uint64_t)(uint32_t)(lhs ^ rhs); break;
                    case BPF_MOV:  r[dst] = (uint64_t)rhs; break;
                    case BPF_ARSH: r[dst] = (uint64_t)(uint32_t)((int32_t)lhs >> (rhs & 31u)); break;
                    case BPF_END:
                        /* Host is little-endian Wasm: BPF_X = TO_BE (byte-swap), BPF_K = TO_LE (mask) */
                        if (src_mode == BPF_X) {
                            if (insn.imm == 16)      r[dst] = (uint64_t)bswap16((uint16_t)r[dst]);
                            else if (insn.imm == 32) r[dst] = (uint64_t)bswap32((uint32_t)r[dst]);
                            else                     r[dst] = bswap64(r[dst]);
                        } else {
                            if (insn.imm == 16)      r[dst] &= 0xFFFFULL;
                            else if (insn.imm == 32) r[dst] &= 0xFFFFFFFFULL;
                        }
                        break;
                    default: vm->trap = SBF_ERR_VERIFY_OPCODE; goto done;
                }
                break;
            }

            case BPF_JMP: {
                if (insn.opcode == OP_EXIT) {
                    if (vm->call_depth == 0) {
                        goto done;
                    }
                    vm->call_depth--;
                    SbfCallFrame *f = &vm->frames[vm->call_depth];
                    vm->pc = f->return_pc;
                    r[6]  = f->saved_r6;
                    r[7]  = f->saved_r7;
                    r[8]  = f->saved_r8;
                    r[9]  = f->saved_r9;
                    r[10] = f->saved_r10;
                    break;
                }
                if (insn.opcode == OP_CALL_SYS) {
                    if (src == 1) {
                        /* BPF-to-BPF internal function call with isolated stack frame + guard gap */
                        if (vm->call_depth + 1 >= SBF_MAX_CALL_DEPTH) {
                            vm->trap = SBF_ERR_CALL_DEPTH;
                            goto done;
                        }
                        SbfCallFrame *f = &vm->frames[vm->call_depth];
                        f->return_pc = vm->pc;
                        f->saved_r6  = r[6];
                        f->saved_r7  = r[7];
                        f->saved_r8  = r[8];
                        f->saved_r9  = r[9];
                        f->saved_r10 = r[10];
                        vm->call_depth++;
                        /* Advance r10 past guard gap into next frame's top */
                        r[10] = SBF_MM_STACK_START
                              + (uint64_t)vm->call_depth * (SBF_STACK_FRAME_SIZE + SBF_STACK_GAP_SIZE)
                              + SBF_STACK_FRAME_SIZE;
                        vm->pc = (uint32_t)((int64_t)vm->pc + (int64_t)insn.imm);
                    } else {
                        /* Multi-value syscall dispatch */
                        SbfSyscallRet sr = sbf_dispatch_syscall(
                            &vm->sys, &vm->mem, insn.imm,
                            r[1], r[2], r[3], r[4], r[5]
                        );
                        vm->cu_used += sr.cu_cost;
                        if (vm->cu_used > vm->cu_budget) {
                            vm->trap = SBF_ERR_CU_EXCEEDED;
                            goto done;
                        }
                        if (sr.err != SBF_OK) {
                            vm->trap = (SbfError)sr.err;
                            goto done;
                        }
                        r[0] = sr.r0;
                    }
                    break;
                }
                if (insn.opcode == OP_JA) {
                    vm->pc = (uint32_t)((int64_t)vm->pc + (int64_t)insn.off);
                    break;
                }
                uint64_t lhs = r[dst];
                uint64_t rhs = (src_mode == BPF_X) ? r[src] : (uint64_t)(int64_t)insn.imm;
                bool take = false;
                switch (op) {
                    case BPF_JEQ:  take = (lhs == rhs); break;
                    case BPF_JGT:  take = (lhs >  rhs); break;
                    case BPF_JGE:  take = (lhs >= rhs); break;
                    case BPF_JSET: take = ((lhs & rhs) != 0); break;
                    case BPF_JNE:  take = (lhs != rhs); break;
                    case BPF_JSGT: take = ((int64_t)lhs >  (int64_t)rhs); break;
                    case BPF_JSGE: take = ((int64_t)lhs >= (int64_t)rhs); break;
                    case BPF_JLT:  take = (lhs <  rhs); break;
                    case BPF_JLE:  take = (lhs <= rhs); break;
                    case BPF_JSLT: take = ((int64_t)lhs <  (int64_t)rhs); break;
                    case BPF_JSLE: take = ((int64_t)lhs <= (int64_t)rhs); break;
                    default: vm->trap = SBF_ERR_VERIFY_OPCODE; goto done;
                }
                if (take) {
                    vm->pc = (uint32_t)((int64_t)vm->pc + (int64_t)insn.off);
                }
                break;
            }

            case BPF_JMP32: {
                uint32_t lhs = (uint32_t)r[dst];
                uint32_t rhs = (src_mode == BPF_X) ? (uint32_t)r[src] : (uint32_t)insn.imm;
                bool take = false;
                switch (op) {
                    case BPF_JEQ:  take = (lhs == rhs); break;
                    case BPF_JGT:  take = (lhs >  rhs); break;
                    case BPF_JGE:  take = (lhs >= rhs); break;
                    case BPF_JSET: take = ((lhs & rhs) != 0); break;
                    case BPF_JNE:  take = (lhs != rhs); break;
                    case BPF_JSGT: take = ((int32_t)lhs >  (int32_t)rhs); break;
                    case BPF_JSGE: take = ((int32_t)lhs >= (int32_t)rhs); break;
                    case BPF_JLT:  take = (lhs <  rhs); break;
                    case BPF_JLE:  take = (lhs <= rhs); break;
                    case BPF_JSLT: take = ((int32_t)lhs <  (int32_t)rhs); break;
                    case BPF_JSLE: take = ((int32_t)lhs <= (int32_t)rhs); break;
                    default: vm->trap = SBF_ERR_VERIFY_OPCODE; goto done;
                }
                if (take) {
                    vm->pc = (uint32_t)((int64_t)vm->pc + (int64_t)insn.off);
                }
                break;
            }

            default:
                vm->trap = SBF_ERR_VERIFY_OPCODE;
                goto done;
        }
    }

done:
    out.r0 = vm->r[0];
    out.cu_used = vm->cu_used;
    out.err = (uint32_t)vm->trap;
    return out;
}
