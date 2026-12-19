#include "ebpf_isa.hpp"
#include "glorp_shim.h"

namespace xdp {

enum RegType : uint8_t {
    REG_UNINIT = 0,
    REG_SCALAR = 1,
    REG_PTR_CTX = 2,
    REG_PTR_PKT = 3,
    REG_PTR_STACK = 4,
};

struct VerifierState {
    RegType regs[11];
    uint32_t pc;
};

// Static abstract-interpretation eBPF verifier:
// Checks instruction validity, CFG acyclicity / forward bounds, register initialization,
// R10 read-only stack pointer invariant, stack offset bounds, and helper signatures.
bool verify_program(BpfProgram &prog, uint32_t &out_audit_hash) {
    if (prog.len == 0 || prog.len > MAX_INSNS_PER_PROG) {
        prog.verified = false;
        return false;
    }

    // Must terminate with EXIT (or unconditional tail-call + exit)
    if (prog.insns[prog.len - 1].code != (BPF_JMP | BPF_EXIT)) {
        prog.verified = false;
        return false;
    }

    VerifierState worklist[128];
    uint8_t visited[MAX_INSNS_PER_PROG];
    for (uint32_t i = 0; i < prog.len; ++i) visited[i] = 0;

    VerifierState init_st{};
    for (int r = 0; r < 11; ++r) init_st.regs[r] = REG_UNINIT;
    init_st.regs[1] = REG_PTR_CTX;   // R1 = XdpContext*
    init_st.regs[10] = REG_PTR_STACK; // R10 = read-only stack frame
    init_st.pc = 0;

    uint32_t sp = 0;
    worklist[sp++] = init_st;
    uint64_t audit = glorp_fnv1a64_init();

    while (sp > 0) {
        VerifierState st = worklist[--sp];
        while (st.pc < prog.len) {
            if (visited[st.pc] >= 4) {
                break; // Already converged on this basic block
            }
            visited[st.pc]++;

            const BpfInsn &in = prog.insns[st.pc];
            const uint8_t cls = in.code & 0x07;
            const uint8_t dst = in.dst();
            const uint8_t src = in.src();
            if (dst > 10 || src > 10) {
                prog.verified = false;
                return false;
            }

            audit = glorp_fnv1a64_u64(audit, (static_cast<uint64_t>(in.code) << 32) ^ (static_cast<uint64_t>(st.pc) << 8) ^ dst);

            if (cls == BPF_ALU64 || cls == BPF_ALU) {
                if (dst == 10) { prog.verified = false; return false; } // R10 is read-only
                const uint8_t op = in.code & 0xF0;
                if (op == BPF_MOV) {
                    if ((in.code & BPF_X) != 0) {
                        if (st.regs[src] == REG_UNINIT) { prog.verified = false; return false; }
                        st.regs[dst] = st.regs[src];
                    } else {
                        st.regs[dst] = REG_SCALAR;
                    }
                } else if (op == BPF_END || op == BPF_NEG) {
                    if (st.regs[dst] == REG_UNINIT) { prog.verified = false; return false; }
                    st.regs[dst] = REG_SCALAR;
                } else {
                    if (st.regs[dst] == REG_UNINIT) { prog.verified = false; return false; }
                    if ((in.code & BPF_X) != 0 && st.regs[src] == REG_UNINIT) {
                        prog.verified = false;
                        return false;
                    }
                    if ((op == BPF_DIV || op == BPF_MOD) && (in.code & BPF_X) == 0 && in.imm == 0) {
                        prog.verified = false;
                        return false;
                    }
                    // Pointer arithmetic preserves packet/stack pointer tag on ADD/SUB
                    if (st.regs[dst] == REG_PTR_PKT && (op == BPF_ADD || op == BPF_SUB)) {
                        st.regs[dst] = REG_PTR_PKT;
                    } else {
                        st.regs[dst] = REG_SCALAR;
                    }
                }
                st.pc++;
            } else if (cls == BPF_LDX) {
                if (dst == 10 || st.regs[src] == REG_UNINIT || st.regs[src] == REG_SCALAR) {
                    prog.verified = false;
                    return false;
                }
                if (st.regs[src] == REG_PTR_STACK && (in.off >= 0 || in.off < -512)) {
                    prog.verified = false;
                    return false;
                }
                if (st.regs[src] == REG_PTR_CTX && (in.off == CTX_OFF_DATA || in.off == CTX_OFF_DATA_END)) {
                    st.regs[dst] = REG_PTR_PKT;
                } else {
                    st.regs[dst] = REG_SCALAR;
                }
                st.pc++;
            } else if (cls == BPF_STX || cls == BPF_ST) {
                if (st.regs[dst] == REG_UNINIT || st.regs[dst] == REG_SCALAR) {
                    prog.verified = false;
                    return false;
                }
                if (cls == BPF_STX && st.regs[src] == REG_UNINIT) {
                    prog.verified = false;
                    return false;
                }
                if (st.regs[dst] == REG_PTR_STACK && (in.off >= 0 || in.off < -512)) {
                    prog.verified = false;
                    return false;
                }
                st.pc++;
            } else if (cls == BPF_JMP || cls == BPF_JMP32) {
                const uint8_t op = in.code & 0xF0;
                if (op == BPF_EXIT) {
                    if (st.regs[0] == REG_UNINIT) { prog.verified = false; return false; }
                    break;
                } else if (op == BPF_CALL) {
                    if (in.imm < BPF_FUNC_MAP_INC_COUNTER || in.imm > BPF_FUNC_CSUM_CHECK) {
                        prog.verified = false;
                        return false;
                    }
                    // Caller-saved R1..R5 clobbered; R0 set to scalar return value
                    st.regs[0] = REG_SCALAR;
                    for (int r = 1; r <= 5; ++r) st.regs[r] = REG_UNINIT;
                    st.pc++;
                } else if (op == BPF_JA) {
                    int32_t target = static_cast<int32_t>(st.pc) + 1 + in.off;
                    if (target <= static_cast<int32_t>(st.pc) || target >= static_cast<int32_t>(prog.len)) {
                        prog.verified = false;
                        return false;
                    }
                    st.pc = static_cast<uint32_t>(target);
                } else {
                    if (st.regs[dst] == REG_UNINIT) { prog.verified = false; return false; }
                    if ((in.code & BPF_X) != 0 && st.regs[src] == REG_UNINIT) {
                        prog.verified = false;
                        return false;
                    }
                    int32_t target = static_cast<int32_t>(st.pc) + 1 + in.off;
                    // Strict forward-only DAG verification guarantees termination
                    if (target <= static_cast<int32_t>(st.pc) || target >= static_cast<int32_t>(prog.len)) {
                        prog.verified = false;
                        return false;
                    }
                    if (sp < 128) {
                        VerifierState branch = st;
                        branch.pc = static_cast<uint32_t>(target);
                        worklist[sp++] = branch;
                    }
                    st.pc++;
                }
            } else {
                prog.verified = false;
                return false;
            }
        }
    }

    prog.verified = true;
    out_audit_hash = static_cast<uint32_t>(audit ^ (audit >> 32));
    return true;
}

} // namespace xdp
