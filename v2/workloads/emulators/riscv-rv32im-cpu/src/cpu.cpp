#include "cpu.hpp"
#include "alu.hpp"

namespace rv32 {

static inline int32_t sext(uint32_t val, int bits) {
    uint32_t shift = static_cast<uint32_t>(32 - bits);
    return static_cast<int32_t>(val << shift) >> shift;
}

void Cpu::init() {
    bus.init();
    reset(0);
}

void Cpu::reset(uint32_t entry_pc) {
    for (int i = 0; i < 32; i++) x[i] = 0;
    pc = entry_pc;
    halted = false;
    ecall_count = 0;
    ebreak_count = 0;
    illegal_count = 0;
    m_ext_count = 0;
    bus.reset();
    csr.reset();
}

void Cpu::step() {
    if (halted) return;

    uint32_t insn = bus.load32(pc);
    uint32_t next_pc = pc + 4u;
    csr.mcycle++;

    uint32_t opcode = insn & 0x7Fu;
    uint32_t rd     = (insn >> 7) & 0x1Fu;
    uint32_t funct3 = (insn >> 12) & 0x7u;
    uint32_t rs1    = (insn >> 15) & 0x1Fu;
    uint32_t rs2    = (insn >> 20) & 0x1Fu;
    uint32_t funct7 = (insn >> 25) & 0x7Fu;

    switch (opcode) {
        case 0x37: { // LUI
            uint32_t imm = insn & 0xFFFFF000u;
            if (rd != 0) x[rd] = imm;
            break;
        }
        case 0x17: { // AUIPC
            uint32_t imm = insn & 0xFFFFF000u;
            if (rd != 0) x[rd] = pc + imm;
            break;
        }
        case 0x6F: { // JAL
            uint32_t raw =
                (((insn >> 31) & 1u) << 20) |
                (((insn >> 12) & 0xFFu) << 12) |
                (((insn >> 20) & 1u) << 11) |
                (((insn >> 21) & 0x3FFu) << 1);
            int32_t imm = sext(raw, 21);
            if (rd != 0) x[rd] = next_pc;
            next_pc = pc + static_cast<uint32_t>(imm);
            break;
        }
        case 0x67: { // JALR
            int32_t imm = sext(insn >> 20, 12);
            uint32_t target = (x[rs1] + static_cast<uint32_t>(imm)) & ~1u;
            if (rd != 0) x[rd] = next_pc;
            next_pc = target;
            break;
        }
        case 0x63: { // BRANCH
            uint32_t raw =
                (((insn >> 31) & 1u) << 12) |
                (((insn >> 7) & 1u) << 11) |
                (((insn >> 25) & 0x3Fu) << 5) |
                (((insn >> 8) & 0xFu) << 1);
            int32_t imm = sext(raw, 13);
            if (eval_branch(funct3, x[rs1], x[rs2])) {
                next_pc = pc + static_cast<uint32_t>(imm);
            }
            break;
        }
        case 0x03: { // LOAD
            int32_t imm = sext(insn >> 20, 12);
            uint32_t addr = x[rs1] + static_cast<uint32_t>(imm);
            uint32_t val = 0;
            bool ok = true;
            switch (funct3) {
                case 0: val = static_cast<uint32_t>(static_cast<int8_t>(bus.load8(addr))); break;  // LB
                case 1:
                    if ((addr & 1u) != 0) {
                        next_pc = csr.enter_trap(pc, CAUSE_MISALIGN_LD, addr);
                        ok = false;
                    } else {
                        val = static_cast<uint32_t>(static_cast<int16_t>(bus.load16(addr))); // LH
                    }
                    break;
                case 2:
                    if ((addr & 3u) != 0) {
                        next_pc = csr.enter_trap(pc, CAUSE_MISALIGN_LD, addr);
                        ok = false;
                    } else {
                        val = bus.load32(addr); // LW
                    }
                    break;
                case 4: val = bus.load8(addr); break;  // LBU
                case 5:
                    if ((addr & 1u) != 0) {
                        next_pc = csr.enter_trap(pc, CAUSE_MISALIGN_LD, addr);
                        ok = false;
                    } else {
                        val = bus.load16(addr); // LHU
                    }
                    break;
                default:
                    illegal_count++;
                    next_pc = csr.enter_trap(pc, CAUSE_ILLEGAL_INSN, insn);
                    ok = false;
                    break;
            }
            if (ok && rd != 0) x[rd] = val;
            break;
        }
        case 0x23: { // STORE
            uint32_t raw = ((insn >> 25) << 5) | ((insn >> 7) & 0x1Fu);
            int32_t imm = sext(raw, 12);
            uint32_t addr = x[rs1] + static_cast<uint32_t>(imm);
            switch (funct3) {
                case 0: bus.store8(addr, static_cast<uint8_t>(x[rs2])); break; // SB
                case 1:
                    if ((addr & 1u) != 0) {
                        next_pc = csr.enter_trap(pc, CAUSE_MISALIGN_ST, addr);
                    } else {
                        bus.store16(addr, static_cast<uint16_t>(x[rs2])); // SH
                    }
                    break;
                case 2:
                    if ((addr & 3u) != 0) {
                        next_pc = csr.enter_trap(pc, CAUSE_MISALIGN_ST, addr);
                    } else {
                        bus.store32(addr, x[rs2]); // SW
                    }
                    break;
                default:
                    illegal_count++;
                    next_pc = csr.enter_trap(pc, CAUSE_ILLEGAL_INSN, insn);
                    break;
            }
            break;
        }
        case 0x13: { // OP-IMM
            uint32_t imm = static_cast<uint32_t>(sext(insn >> 20, 12));
            uint32_t res = alu_op_imm(funct3, funct7, x[rs1], imm);
            if (rd != 0) x[rd] = res;
            break;
        }
        case 0x33: { // OP (RV32I + RV32M)
            if (funct7 == 1u) m_ext_count++;
            uint32_t res = alu_op_reg(funct3, funct7, x[rs1], x[rs2]);
            if (rd != 0) x[rd] = res;
            break;
        }
        case 0x0F: { // FENCE / FENCE.I (no-op in single-hart sequential core)
            break;
        }
        case 0x73: { // SYSTEM + Zicsr
            uint16_t csr_addr = static_cast<uint16_t>(insn >> 20);
            if (funct3 == 0) {
                if (csr_addr == 0x000) { // ECALL
                    ecall_count++;
                    if (csr.mtvec != 0) {
                        next_pc = csr.enter_trap(pc, CAUSE_ECALL_M, 0);
                    } else {
                        halted = true;
                    }
                } else if (csr_addr == 0x001) { // EBREAK
                    ebreak_count++;
                    if (csr.mtvec != 0) {
                        next_pc = csr.enter_trap(pc, CAUSE_BREAKPOINT, pc);
                    } else {
                        halted = true;
                    }
                } else if (csr_addr == 0x302) { // MRET
                    next_pc = csr.mret();
                } else if (csr_addr == 0x105) { // WFI
                    // no-op
                } else {
                    illegal_count++;
                    next_pc = csr.enter_trap(pc, CAUSE_ILLEGAL_INSN, insn);
                }
            } else {
                uint32_t old_val = 0;
                if (!csr.read(csr_addr, old_val)) {
                    illegal_count++;
                    next_pc = csr.enter_trap(pc, CAUSE_ILLEGAL_INSN, insn);
                    break;
                }
                uint32_t src = (funct3 & 4u) != 0 ? rs1 : x[rs1];
                uint32_t new_val = old_val;
                bool do_write = true;
                switch (funct3 & 3u) {
                    case 1: new_val = src; break;                 // CSRRW / CSRRWI
                    case 2: new_val = old_val | src; do_write = (rs1 != 0); break; // CSRRS / CSRRSI
                    case 3: new_val = old_val & ~src; do_write = (rs1 != 0); break; // CSRRC / CSRRCI
                    default: do_write = false; break;
                }
                if (do_write) csr.write(csr_addr, new_val);
                if (rd != 0) x[rd] = old_val;
            }
            break;
        }
        default: {
            illegal_count++;
            if (csr.mtvec != 0) {
                next_pc = csr.enter_trap(pc, CAUSE_ILLEGAL_INSN, insn);
            } else {
                halted = true;
            }
            break;
        }
    }

    x[0] = 0;
    csr.minstret++;
    pc = next_pc;
}

void Cpu::run(uint32_t max_steps) {
    for (uint32_t i = 0; i < max_steps; i++) {
        if (halted) break;
        step();
    }
}

} // namespace rv32
