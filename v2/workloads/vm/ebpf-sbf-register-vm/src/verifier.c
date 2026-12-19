#include "verifier.h"
#include "glorp_shim.h"
#include <string.h>

static bool is_known_syscall(int32_t imm) {
    switch (imm) {
        case SYS_BLAKE3:
        case SYS_XXHASH64:
        case SYS_MEMCPY:
        case SYS_MEMSET:
        case SYS_MEMCMP:
        case SYS_ORACLE_TWAP:
        case SYS_AMM_SWAP_QUOTE:
        case SYS_LOG_METRIC:
            return true;
        default:
            return false;
    }
}

/* Abstract register initialization bitmask (bits 0..10) per PC for static dataflow verification */
SbfVerifyReport sbf_verify_program(const SbfInsn *prog, uint32_t n_insns) {
    SbfVerifyReport rep = { SBF_OK, 0, 0, 0, 0 };
    if (!prog || n_insns == 0 || n_insns > 4096) {
        rep.err = SBF_ERR_VERIFY_EMPTY;
        return rep;
    }

    /* Pass 1: mark valid instruction boundaries (second word of LDDW is not a valid jump target) */
    uint8_t *valid_pc = (uint8_t *)glorp_calloc(n_insns, 1);
    for (uint32_t pc = 0; pc < n_insns; pc++) {
        valid_pc[pc] = 1;
        SbfInsn insn = prog[pc];
        if (insn.opcode == OP_LDDW) {
            if (pc + 1 >= n_insns) {
                rep.err = SBF_ERR_VERIFY_LDDW_SPLIT;
                rep.fail_pc = pc;
                return rep;
            }
            if (prog[pc + 1].opcode != 0 || prog[pc + 1].regs != 0 || prog[pc + 1].off != 0) {
                rep.err = SBF_ERR_VERIFY_LDDW_SPLIT;
                rep.fail_pc = pc + 1;
                return rep;
            }
            pc++; /* skip second 8-byte slot; valid_pc[pc] remains 0 */
        }
    }

    /* Pass 2: per-instruction syntactic, register, div-zero, shift, and branch target checks */
    for (uint32_t pc = 0; pc < n_insns; pc++) {
        if (!valid_pc[pc]) continue;
        rep.insn_checked++;
        SbfInsn insn = prog[pc];
        uint8_t cls = insn.opcode & 0x07u;
        uint8_t dst = sbf_dst(insn);
        uint8_t src = sbf_src(insn);
        uint8_t op  = insn.opcode & 0xF0u;
        uint8_t src_mode = insn.opcode & 0x08u;

        if (dst > 10 || src > 10) {
            rep.err = SBF_ERR_VERIFY_REG;
            rep.fail_pc = pc;
            return rep;
        }

        switch (cls) {
            case BPF_LD:
                if (insn.opcode != OP_LDDW) {
                    rep.err = SBF_ERR_VERIFY_OPCODE;
                    rep.fail_pc = pc;
                    return rep;
                }
                if (dst == 10) {
                    rep.err = SBF_ERR_VERIFY_R10_WRITE;
                    rep.fail_pc = pc;
                    return rep;
                }
                break;

            case BPF_LDX:
                if (insn.opcode != OP_LDXB && insn.opcode != OP_LDXH &&
                    insn.opcode != OP_LDXW && insn.opcode != OP_LDXDW) {
                    rep.err = SBF_ERR_VERIFY_OPCODE;
                    rep.fail_pc = pc;
                    return rep;
                }
                if (dst == 10) {
                    rep.err = SBF_ERR_VERIFY_R10_WRITE;
                    rep.fail_pc = pc;
                    return rep;
                }
                break;

            case BPF_ST:
                if (insn.opcode != OP_STB && insn.opcode != OP_STH &&
                    insn.opcode != OP_STW && insn.opcode != OP_STDW) {
                    rep.err = SBF_ERR_VERIFY_OPCODE;
                    rep.fail_pc = pc;
                    return rep;
                }
                break;

            case BPF_STX:
                if (insn.opcode != OP_STXB && insn.opcode != OP_STXH &&
                    insn.opcode != OP_STXW && insn.opcode != OP_STXDW) {
                    rep.err = SBF_ERR_VERIFY_OPCODE;
                    rep.fail_pc = pc;
                    return rep;
                }
                break;

            case BPF_ALU:
            case BPF_ALU64:
                if (dst == 10) {
                    rep.err = SBF_ERR_VERIFY_R10_WRITE;
                    rep.fail_pc = pc;
                    return rep;
                }
                if (op == BPF_END) {
                    if (cls != BPF_ALU || (insn.imm != 16 && insn.imm != 32 && insn.imm != 64)) {
                        rep.err = SBF_ERR_VERIFY_OPCODE;
                        rep.fail_pc = pc;
                        return rep;
                    }
                } else if (op == BPF_NEG) {
                    if (src_mode != BPF_K) {
                        rep.err = SBF_ERR_VERIFY_OPCODE;
                        rep.fail_pc = pc;
                        return rep;
                    }
                } else if (op <= BPF_ARSH || op == BPF_SDIV) {
                    if ((op == BPF_DIV || op == BPF_MOD || op == BPF_SDIV) && src_mode == BPF_K && insn.imm == 0) {
                        rep.err = SBF_ERR_VERIFY_DIV_ZERO_IMM;
                        rep.fail_pc = pc;
                        return rep;
                    }
                    if ((op == BPF_LSH || op == BPF_RSH || op == BPF_ARSH) && src_mode == BPF_K) {
                        int32_t max_sh = (cls == BPF_ALU64) ? 64 : 32;
                        if (insn.imm < 0 || insn.imm >= max_sh) {
                            rep.err = SBF_ERR_VERIFY_SHIFT_OOB;
                            rep.fail_pc = pc;
                            return rep;
                        }
                    }
                } else {
                    rep.err = SBF_ERR_VERIFY_OPCODE;
                    rep.fail_pc = pc;
                    return rep;
                }
                break;

            case BPF_JMP:
            case BPF_JMP32:
                if (insn.opcode == OP_EXIT) {
                    break;
                }
                if (insn.opcode == OP_CALL_SYS) {
                    if (src == 0) {
                        if (!is_known_syscall(insn.imm)) {
                            rep.err = SBF_ERR_VERIFY_SYSCALL;
                            rep.fail_pc = pc;
                            return rep;
                        }
                    } else if (src == 1) {
                        int64_t target = (int64_t)pc + 1 + (int64_t)insn.imm;
                        if (target < 0 || target >= (int64_t)n_insns || !valid_pc[target]) {
                            rep.err = SBF_ERR_VERIFY_JUMP_TARGET;
                            rep.fail_pc = pc;
                            return rep;
                        }
                        rep.cfg_edges++;
                    } else {
                        rep.err = SBF_ERR_VERIFY_OPCODE;
                        rep.fail_pc = pc;
                        return rep;
                    }
                    break;
                }
                if (insn.opcode == OP_JA) {
                    int64_t target = (int64_t)pc + 1 + (int64_t)insn.off;
                    if (target < 0 || target >= (int64_t)n_insns || !valid_pc[target]) {
                        rep.err = SBF_ERR_VERIFY_JUMP_TARGET;
                        rep.fail_pc = pc;
                        return rep;
                    }
                    rep.cfg_edges++;
                    break;
                }
                if ((op >= BPF_JEQ && op <= BPF_JSGE) || (op >= BPF_JLT && op <= BPF_JSLE)) {
                    int64_t target = (int64_t)pc + 1 + (int64_t)insn.off;
                    if (target < 0 || target >= (int64_t)n_insns || !valid_pc[target]) {
                        rep.err = SBF_ERR_VERIFY_JUMP_TARGET;
                        rep.fail_pc = pc;
                        return rep;
                    }
                    rep.cfg_edges += 2;
                    break;
                }
                rep.err = SBF_ERR_VERIFY_OPCODE;
                rep.fail_pc = pc;
                return rep;

            default:
                rep.err = SBF_ERR_VERIFY_OPCODE;
                rep.fail_pc = pc;
                return rep;
        }
    }

    /* Check last instruction terminates (EXIT or JA) */
    uint32_t last_pc = n_insns - 1;
    while (last_pc > 0 && !valid_pc[last_pc]) last_pc--;
    if (prog[last_pc].opcode != OP_EXIT && prog[last_pc].opcode != OP_JA) {
        rep.err = SBF_ERR_VERIFY_NO_EXIT;
        rep.fail_pc = last_pc;
        return rep;
    }

    /* Pass 3: Forward definite-initialization dataflow analysis on r0..r10.
     * At entrypoint (pc=0), r1 (input ptr) and r10 (frame ptr) are initialized.
     * At local function entries (targets of CALL src=1), caller passes r1..r5 and r10. */
    uint16_t *in_mask = (uint16_t *)glorp_calloc(n_insns, sizeof(uint16_t));
    uint8_t *reached  = (uint8_t *)glorp_calloc(n_insns, 1);
    uint8_t *queued   = (uint8_t *)glorp_calloc(n_insns, 1);
    uint32_t *queue   = (uint32_t *)glorp_calloc(n_insns + 4, sizeof(uint32_t));
    uint32_t q_head = 0, q_tail = 0;

    in_mask[0] = (uint16_t)((1u << 1) | (1u << 10));
    reached[0] = 1;
    queued[0] = 1;
    queue[q_tail++] = 0;

    /* Also seed local call entry targets with calling-convention arg mask if reached */
    while (q_head != q_tail && rep.dataflow_iters < 65536) {
        uint32_t pc = queue[q_head++];
        if (q_head >= n_insns + 4) q_head = 0;
        queued[pc] = 0;
        rep.dataflow_iters++;

        SbfInsn insn = prog[pc];
        uint16_t mask = in_mask[pc];
        uint8_t cls = insn.opcode & 0x07u;
        uint8_t dst = sbf_dst(insn);
        uint8_t src = sbf_src(insn);
        uint8_t op  = insn.opcode & 0xF0u;
        uint8_t src_mode = insn.opcode & 0x08u;

        /* Check read operands are initialized */
        uint16_t need = 0;
        uint16_t out_mask = mask;
        uint32_t next_pc = (insn.opcode == OP_LDDW) ? (pc + 2) : (pc + 1);

        if (cls == BPF_LD) {
            out_mask |= (uint16_t)(1u << dst);
        } else if (cls == BPF_LDX) {
            need |= (uint16_t)(1u << src);
            out_mask |= (uint16_t)(1u << dst);
        } else if (cls == BPF_ST) {
            need |= (uint16_t)(1u << dst);
        } else if (cls == BPF_STX) {
            need |= (uint16_t)((1u << dst) | (1u << src));
        } else if (cls == BPF_ALU || cls == BPF_ALU64) {
            if (op == BPF_MOV) {
                if (src_mode == BPF_X) need |= (uint16_t)(1u << src);
            } else if (op == BPF_NEG || op == BPF_END) {
                need |= (uint16_t)(1u << dst);
            } else {
                need |= (uint16_t)(1u << dst);
                if (src_mode == BPF_X) need |= (uint16_t)(1u << src);
            }
            out_mask |= (uint16_t)(1u << dst);
        } else if (cls == BPF_JMP || cls == BPF_JMP32) {
            if (insn.opcode == OP_EXIT) {
                need |= (uint16_t)(1u << 0); /* r0 return value must be defined */
            } else if (insn.opcode == OP_CALL_SYS) {
                /* Syscalls / local calls clobber r1..r5 and define r0; preserve r6..r10 */
                if (src == 1) {
                    uint32_t callee = (uint32_t)((int64_t)pc + 1 + (int64_t)insn.imm);
                    /* Propagate r1..r5 defined bits + r10 into callee entry */
                    uint16_t callee_mask = (uint16_t)((mask & 0x003Eu) | (1u << 10));
                    if (!reached[callee] || ((in_mask[callee] & callee_mask) != in_mask[callee])) {
                        in_mask[callee] = reached[callee] ? (uint16_t)(in_mask[callee] & callee_mask) : callee_mask;
                        reached[callee] = 1;
                        if (!queued[callee]) {
                            queued[callee] = 1;
                            queue[q_tail++] = callee;
                            if (q_tail >= n_insns + 4) q_tail = 0;
                        }
                    }
                }
                out_mask = (uint16_t)((mask & 0x07C0u) | (1u << 0));
            } else if (insn.opcode != OP_JA) {
                need |= (uint16_t)(1u << dst);
                if (src_mode == BPF_X) need |= (uint16_t)(1u << src);
            }
        }

        if ((mask & need) != need) {
            rep.err = SBF_ERR_VERIFY_UNINIT_REG;
            rep.fail_pc = pc;
            return rep;
        }

        /* Propagate to successors */
        if (insn.opcode == OP_EXIT) {
            continue;
        }
        if (insn.opcode == OP_JA) {
            uint32_t target = (uint32_t)((int64_t)pc + 1 + (int64_t)insn.off);
            if (!reached[target] || ((in_mask[target] & out_mask) != in_mask[target])) {
                in_mask[target] = reached[target] ? (uint16_t)(in_mask[target] & out_mask) : out_mask;
                reached[target] = 1;
                if (!queued[target]) {
                    queued[target] = 1;
                    queue[q_tail++] = target;
                    if (q_tail >= n_insns + 4) q_tail = 0;
                }
            }
            continue;
        }

        if (next_pc < n_insns) {
            if (!reached[next_pc] || ((in_mask[next_pc] & out_mask) != in_mask[next_pc])) {
                in_mask[next_pc] = reached[next_pc] ? (uint16_t)(in_mask[next_pc] & out_mask) : out_mask;
                reached[next_pc] = 1;
                if (!queued[next_pc]) {
                    queued[next_pc] = 1;
                    queue[q_tail++] = next_pc;
                    if (q_tail >= n_insns + 4) q_tail = 0;
                }
            }
        }
        if ((cls == BPF_JMP || cls == BPF_JMP32) && insn.opcode != OP_CALL_SYS) {
            uint32_t target = (uint32_t)((int64_t)pc + 1 + (int64_t)insn.off);
            if (!reached[target] || ((in_mask[target] & out_mask) != in_mask[target])) {
                in_mask[target] = reached[target] ? (uint16_t)(in_mask[target] & out_mask) : out_mask;
                reached[target] = 1;
                if (!queued[target]) {
                    queued[target] = 1;
                    queue[q_tail++] = target;
                    if (q_tail >= n_insns + 4) q_tail = 0;
                }
            }
        }
    }

    return rep;
}
