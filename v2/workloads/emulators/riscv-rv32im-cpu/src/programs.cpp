#include "programs.hpp"

namespace rv32 {

namespace enc {
[[maybe_unused]] inline uint32_t R(uint32_t f7, uint32_t rs2, uint32_t rs1, uint32_t f3, uint32_t rd, uint32_t op) {
    return ((f7 & 0x7Fu) << 25) | ((rs2 & 31u) << 20) | ((rs1 & 31u) << 15) |
           ((f3 & 7u) << 12) | ((rd & 31u) << 7) | (op & 0x7Fu);
}
[[maybe_unused]] inline uint32_t I(int32_t imm, uint32_t rs1, uint32_t f3, uint32_t rd, uint32_t op) {
    return ((static_cast<uint32_t>(imm) & 0xFFFu) << 20) | ((rs1 & 31u) << 15) |
           ((f3 & 7u) << 12) | ((rd & 31u) << 7) | (op & 0x7Fu);
}
[[maybe_unused]] inline uint32_t S(int32_t imm, uint32_t rs2, uint32_t rs1, uint32_t f3, uint32_t op) {
    uint32_t u = static_cast<uint32_t>(imm);
    return (((u >> 5) & 0x7Fu) << 25) | ((rs2 & 31u) << 20) | ((rs1 & 31u) << 15) |
           ((f3 & 7u) << 12) | ((u & 0x1Fu) << 7) | (op & 0x7Fu);
}
[[maybe_unused]] inline uint32_t B(int32_t imm, uint32_t rs2, uint32_t rs1, uint32_t f3) {
    uint32_t u = static_cast<uint32_t>(imm);
    return (((u >> 12) & 1u) << 31) | (((u >> 5) & 0x3Fu) << 25) |
           ((rs2 & 31u) << 20) | ((rs1 & 31u) << 15) | ((f3 & 7u) << 12) |
           (((u >> 1) & 0xFu) << 8) | (((u >> 11) & 1u) << 7) | 0x63u;
}
[[maybe_unused]] inline uint32_t U(uint32_t imm, uint32_t rd, uint32_t op) {
    return (imm & 0xFFFFF000u) | ((rd & 31u) << 7) | (op & 0x7Fu);
}
[[maybe_unused]] inline uint32_t J(int32_t imm, uint32_t rd) {
    uint32_t u = static_cast<uint32_t>(imm);
    return (((u >> 20) & 1u) << 31) | (((u >> 1) & 0x3FFu) << 21) |
           (((u >> 11) & 1u) << 20) | (((u >> 12) & 0xFFu) << 12) |
           ((rd & 31u) << 7) | 0x6Fu;
}

[[maybe_unused]] inline uint32_t ADDI(uint32_t rd, uint32_t rs1, int32_t imm) { return I(imm, rs1, 0, rd, 0x13); }
[[maybe_unused]] inline uint32_t SLTI(uint32_t rd, uint32_t rs1, int32_t imm) { return I(imm, rs1, 2, rd, 0x13); }
[[maybe_unused]] inline uint32_t XORI(uint32_t rd, uint32_t rs1, int32_t imm) { return I(imm, rs1, 4, rd, 0x13); }
[[maybe_unused]] inline uint32_t ORI(uint32_t rd, uint32_t rs1, int32_t imm)  { return I(imm, rs1, 6, rd, 0x13); }
[[maybe_unused]] inline uint32_t ANDI(uint32_t rd, uint32_t rs1, int32_t imm) { return I(imm, rs1, 7, rd, 0x13); }
[[maybe_unused]] inline uint32_t SLLI(uint32_t rd, uint32_t rs1, uint32_t sh) { return R(0, sh, rs1, 1, rd, 0x13); }
[[maybe_unused]] inline uint32_t SRLI(uint32_t rd, uint32_t rs1, uint32_t sh) { return R(0, sh, rs1, 5, rd, 0x13); }
[[maybe_unused]] inline uint32_t SRAI(uint32_t rd, uint32_t rs1, uint32_t sh) { return R(0x20, sh, rs1, 5, rd, 0x13); }

[[maybe_unused]] inline uint32_t ADD(uint32_t rd, uint32_t rs1, uint32_t rs2)  { return R(0, rs2, rs1, 0, rd, 0x33); }
[[maybe_unused]] inline uint32_t SUB(uint32_t rd, uint32_t rs1, uint32_t rs2)  { return R(0x20, rs2, rs1, 0, rd, 0x33); }
[[maybe_unused]] inline uint32_t SLT(uint32_t rd, uint32_t rs1, uint32_t rs2)  { return R(0, rs2, rs1, 2, rd, 0x33); }
[[maybe_unused]] inline uint32_t XOR(uint32_t rd, uint32_t rs1, uint32_t rs2)  { return R(0, rs2, rs1, 4, rd, 0x33); }
[[maybe_unused]] inline uint32_t MUL(uint32_t rd, uint32_t rs1, uint32_t rs2)  { return R(1, rs2, rs1, 0, rd, 0x33); }
[[maybe_unused]] inline uint32_t MULH(uint32_t rd, uint32_t rs1, uint32_t rs2) { return R(1, rs2, rs1, 1, rd, 0x33); }
[[maybe_unused]] inline uint32_t MULHSU(uint32_t rd, uint32_t rs1, uint32_t rs2){return R(1, rs2, rs1, 2, rd, 0x33); }
[[maybe_unused]] inline uint32_t MULHU(uint32_t rd, uint32_t rs1, uint32_t rs2){ return R(1, rs2, rs1, 3, rd, 0x33); }
[[maybe_unused]] inline uint32_t DIV(uint32_t rd, uint32_t rs1, uint32_t rs2)  { return R(1, rs2, rs1, 4, rd, 0x33); }
[[maybe_unused]] inline uint32_t DIVU(uint32_t rd, uint32_t rs1, uint32_t rs2) { return R(1, rs2, rs1, 5, rd, 0x33); }
[[maybe_unused]] inline uint32_t REM(uint32_t rd, uint32_t rs1, uint32_t rs2)  { return R(1, rs2, rs1, 6, rd, 0x33); }
[[maybe_unused]] inline uint32_t REMU(uint32_t rd, uint32_t rs1, uint32_t rs2) { return R(1, rs2, rs1, 7, rd, 0x33); }

[[maybe_unused]] inline uint32_t LB(uint32_t rd, uint32_t rs1, int32_t imm)  { return I(imm, rs1, 0, rd, 0x03); }
[[maybe_unused]] inline uint32_t LH(uint32_t rd, uint32_t rs1, int32_t imm)  { return I(imm, rs1, 1, rd, 0x03); }
[[maybe_unused]] inline uint32_t LW(uint32_t rd, uint32_t rs1, int32_t imm)  { return I(imm, rs1, 2, rd, 0x03); }
[[maybe_unused]] inline uint32_t LBU(uint32_t rd, uint32_t rs1, int32_t imm) { return I(imm, rs1, 4, rd, 0x03); }
[[maybe_unused]] inline uint32_t SB(uint32_t rs2, uint32_t rs1, int32_t imm) { return S(imm, rs2, rs1, 0, 0x23); }
[[maybe_unused]] inline uint32_t SW(uint32_t rs2, uint32_t rs1, int32_t imm) { return S(imm, rs2, rs1, 2, 0x23); }

[[maybe_unused]] inline uint32_t BEQ(uint32_t rs1, uint32_t rs2, int32_t imm)  { return B(imm, rs2, rs1, 0); }
[[maybe_unused]] inline uint32_t BNE(uint32_t rs1, uint32_t rs2, int32_t imm)  { return B(imm, rs2, rs1, 1); }
[[maybe_unused]] inline uint32_t BLT(uint32_t rs1, uint32_t rs2, int32_t imm)  { return B(imm, rs2, rs1, 4); }
[[maybe_unused]] inline uint32_t BGE(uint32_t rs1, uint32_t rs2, int32_t imm)  { return B(imm, rs2, rs1, 5); }
[[maybe_unused]] inline uint32_t LUI(uint32_t rd, uint32_t imm20) { return U(imm20 << 12, rd, 0x37); }
[[maybe_unused]] inline uint32_t JAL(uint32_t rd, int32_t imm)    { return J(imm, rd); }
[[maybe_unused]] inline uint32_t JALR(uint32_t rd, uint32_t rs1, int32_t imm) { return I(imm, rs1, 0, rd, 0x67); }

[[maybe_unused]] inline uint32_t CSRRW(uint32_t rd, uint16_t csr, uint32_t rs1) { return I(csr, rs1, 1, rd, 0x73); }
[[maybe_unused]] inline uint32_t CSRRS(uint32_t rd, uint16_t csr, uint32_t rs1) { return I(csr, rs1, 2, rd, 0x73); }
[[maybe_unused]] inline uint32_t ECALL()  { return 0x00000073u; }
[[maybe_unused]] inline uint32_t EBREAK() { return 0x00100073u; }
[[maybe_unused]] inline uint32_t MRET()   { return 0x30200073u; }
} // namespace enc

using namespace enc;

// Program 1: Installs M-mode trap handler at 0x400, executes ECALL syscalls, EBREAK,
// and intentional illegal instruction recovery, advancing mepc += 4 on MRET.
void load_trap_and_syscall_program(Cpu& cpu) {
    cpu.reset(0x100);
    // Main at 0x100
    uint32_t p = 0x100;
    auto emit = [&](uint32_t w) { cpu.bus.store32(p, w); p += 4; };

    emit(ADDI(5, 0, 0x400));                // t0 = 0x400 (trap handler)
    emit(CSRRW(0, CSR_MTVEC, 5));           // mtvec = 0x400
    emit(ADDI(17, 0, 1));                   // a7 = 1 (syscall: accum = accum * 3 + a0)
    emit(ADDI(10, 0, 7));                   // a0 = 7
    emit(ADDI(11, 0, 24));                  // a1 = loop count 24
    // loop at p:
    uint32_t loop_pc = p;
    emit(ECALL());                          // syscall 1
    emit(EBREAK());                         // breakpoint trap (increments s1)
    emit(0xFFFFFFFFu);                      // illegal instruction (caught & skipped)
    emit(ADDI(10, 10, 3));                  // a0 += 3
    emit(ADDI(11, 11, -1));                 // a1--
    emit(BNE(11, 0, static_cast<int32_t>(loop_pc - (p))));
    // Clear mtvec and ECALL to halt cleanly
    emit(CSRRW(0, CSR_MTVEC, 0));
    emit(ECALL());

    // Trap handler at 0x400:
    // Checks mcause: 11 = ECALL (s0 += a0 * 5 + 1), 3 = EBREAK (s1++), 2 = ILLEGAL (s2++)
    p = 0x400;
    emit(CSRRW(0, CSR_MSCRATCH, 6));        // save t1
    emit(CSRRS(6, CSR_MCAUSE, 0));          // t1 = mcause
    emit(ADDI(7, 0, 11));                   // t2 = 11
    emit(BNE(6, 7, 20));                    // if not ECALL -> check EBREAK (+20)
    emit(ADDI(7, 0, 5));
    emit(MUL(7, 10, 7));                    // t2 = a0 * 5
    emit(ADD(8, 8, 7));                     // s0 += a0 * 5
    emit(JAL(0, 24));                       // -> advance mepc (+24)
    // check EBREAK:
    emit(ADDI(7, 0, 3));
    emit(BNE(6, 7, 12));                    // if not EBREAK -> illegal (+12)
    emit(ADDI(9, 9, 1));                    // s1++
    emit(JAL(0, 8));                        // -> advance mepc
    // illegal:
    emit(ADDI(18, 18, 1));                  // a2++
    // advance mepc += 4 and MRET:
    emit(CSRRS(6, CSR_MEPC, 0));
    emit(ADDI(6, 6, 4));
    emit(CSRRW(0, CSR_MEPC, 6));
    emit(CSRRS(6, CSR_MSCRATCH, 0));        // restore t1
    emit(MRET());
}

// Program 2: RV32M full multiply/divide kernel across signed/unsigned edge cases & PRNG matrix dot
void load_m_ext_math_program(Cpu& cpu) {
    cpu.reset(0x100);
    uint32_t p = 0x100;
    auto emit = [&](uint32_t w) { cpu.bus.store32(p, w); p += 4; };

    emit(LUI(1, 0x12345));                  // x1 = 0x12345000
    emit(ADDI(1, 1, 0x678));                // x1 = 0x12345678
    emit(LUI(2, 0x80000));                  // x2 = INT32_MIN
    emit(ADDI(3, 0, -1));                   // x3 = -1
    emit(ADDI(4, 0, 0));                    // x4 = 0
    // Test INT32_MIN / -1 and / 0 edge cases
    emit(DIV(5, 2, 3));                     // x5 = INT32_MIN
    emit(REM(6, 2, 3));                     // x6 = 0
    emit(DIVU(7, 1, 4));                    // x7 = 0xFFFFFFFF
    emit(REMU(8, 1, 4));                    // x8 = x1
    // Loop 64 iterations computing MUL/MULH/MULHSU/MULHU/DIV/REM mix
    emit(ADDI(10, 0, 64));                  // counter = 64
    emit(ADDI(11, 0, 0));                   // acc = 0
    uint32_t loop_pc = p;
    emit(MUL(12, 1, 2));
    emit(MULH(13, 1, 2));
    emit(MULHSU(14, 2, 1));
    emit(MULHU(15, 1, 2));
    emit(XOR(11, 11, 12));
    emit(ADD(11, 11, 13));
    emit(XOR(11, 11, 14));
    emit(ADD(11, 11, 15));
    emit(ORI(16, 10, 3));                   // non-zero divisor
    emit(DIV(17, 11, 16));
    emit(REM(18, 11, 16));
    emit(ADD(1, 1, 17));
    emit(XOR(2, 2, 18));
    emit(ADDI(10, 10, -1));
    emit(BNE(10, 0, static_cast<int32_t>(loop_pc - p)));
    emit(ECALL());
}

// Program 3: Bottom-up in-place insertion/comb sort + byte/halfword/word memory digest in 1MB RAM
void load_mergesort_program(Cpu& cpu) {
    cpu.reset(0x100);
    const uint32_t arr_addr = 0x20000;
    const uint32_t arr_len  = 192;
    uint32_t seed = 0xA5A55A5Au;
    for (uint32_t i = 0; i < arr_len; i++) {
        seed = seed * 1664525u + 1013904223u;
        cpu.bus.store32(arr_addr + i * 4u, seed);
    }

    uint32_t p = 0x100;
    auto emit = [&](uint32_t w) { cpu.bus.store32(p, w); p += 4; };

    emit(LUI(2, 0x000F0));                  // sp = 0xF0000
    emit(LUI(10, arr_addr >> 12));          // a0 = arr_addr
    emit(ADDI(11, 0, static_cast<int32_t>(arr_len))); // a1 = len
    // Insertion sort in RISC-V:
    // t0 (x5) = i = 1
    emit(ADDI(5, 0, 1));
    uint32_t outer = p;
    uint32_t br_outer_done = p; emit(0);    // patched below
    // t1 = key = arr[i]
    emit(SLLI(6, 5, 2));
    emit(ADD(6, 10, 6));
    emit(LW(7, 6, 0));                      // x7 = key
    // t3 (x28) = j = i - 1
    emit(ADDI(28, 5, -1));
    uint32_t inner = p;
    uint32_t br_inner_end1 = p; emit(0);    // patched below
    emit(SLLI(29, 28, 2));
    emit(ADD(29, 10, 29));
    emit(LW(30, 29, 0));                    // x30 = arr[j]
    uint32_t br_inner_end2 = p; emit(0);    // patched below
    emit(SW(30, 29, 4));                    // arr[j+1] = arr[j]
    emit(ADDI(28, 28, -1));                 // j--
    emit(JAL(0, static_cast<int32_t>(inner - p)));
    // place key:
    uint32_t place_key = p;
    cpu.bus.store32(br_inner_end1, BLT(28, 0, static_cast<int32_t>(place_key - br_inner_end1)));
    cpu.bus.store32(br_inner_end2, BGE(7, 30, static_cast<int32_t>(place_key - br_inner_end2)));
    emit(ADDI(28, 28, 1));
    emit(SLLI(29, 28, 2));
    emit(ADD(29, 10, 29));
    emit(SW(7, 29, 0));
    emit(ADDI(5, 5, 1));                    // i++
    emit(JAL(0, static_cast<int32_t>(outer - p)));
    uint32_t sort_done = p;
    cpu.bus.store32(br_outer_done, BGE(5, 11, static_cast<int32_t>(sort_done - br_outer_done)));
    // Now scan byte/halfword loads across sorted array into x12
    emit(ADDI(12, 0, 0));
    emit(ADDI(5, 0, 0));
    uint32_t scan = p;
    uint32_t br_scan_done = p; emit(0);     // patched below
    emit(SLLI(6, 5, 2));
    emit(ADD(6, 10, 6));
    emit(LB(7, 6, 0));
    emit(LH(28, 6, 2));
    emit(LBU(29, 6, 1));
    emit(XOR(12, 12, 7));
    emit(ADD(12, 12, 28));
    emit(XOR(12, 12, 29));
    emit(ADDI(5, 5, 1));
    emit(JAL(0, static_cast<int32_t>(scan - p)));
    uint32_t scan_done = p;
    cpu.bus.store32(br_scan_done, BGE(5, 11, static_cast<int32_t>(scan_done - br_scan_done)));
    emit(ECALL());
}

} // namespace rv32
