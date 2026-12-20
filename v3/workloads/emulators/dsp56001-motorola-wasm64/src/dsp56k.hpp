#pragma once

#include <stdint.h>

namespace dsp56k {

static constexpr uint32_t MEM_SIZE = 4096;
static constexpr uint32_t WORD24_MASK = 0xFFFFFFu;
static constexpr int64_t ACC56_SIGN_BIT = (int64_t(1) << 55);
static constexpr int64_t ACC56_MASK = (int64_t(1) << 56) - 1;

// Status Register (SR) bits
enum SrBits : uint16_t {
    CCR_C = (1u << 0),  // Carry
    CCR_V = (1u << 1),  // Overflow
    CCR_Z = (1u << 2),  // Zero
    CCR_N = (1u << 3),  // Negative
    CCR_U = (1u << 4),  // Unnormalized
    CCR_E = (1u << 5),  // Extension
    CCR_L = (1u << 6),  // Limit (sticky)
    CCR_S = (1u << 7),  // Scaling (sticky)
    MR_S0 = (1u << 10), // Scaling mode bit 0
    MR_S1 = (1u << 11), // Scaling mode bit 1
    MR_LF = (1u << 15), // Loop Flag
};

// Registers for parallel moves and ALU operands
enum RegId : uint8_t {
    REG_X0 = 0,
    REG_X1 = 1,
    REG_Y0 = 2,
    REG_Y1 = 3,
    REG_A0 = 4,
    REG_B0 = 5,
    REG_A2 = 6,
    REG_B2 = 7,
    REG_A1 = 8,
    REG_B1 = 9,
    REG_A  = 10, // Read with 24-bit limiting/scaling; write sign-extends into A2 and clears A0
    REG_B  = 11,
    REG_R0 = 16, REG_R1 = 17, REG_R2 = 18, REG_R3 = 19,
    REG_R4 = 20, REG_R5 = 21, REG_R6 = 22, REG_R7 = 23,
    REG_N0 = 24, REG_N1 = 25, REG_N2 = 26, REG_N3 = 27,
    REG_N4 = 28, REG_N5 = 29, REG_N6 = 30, REG_N7 = 31,
    REG_M0 = 32, REG_M1 = 33, REG_M2 = 34, REG_M3 = 35,
    REG_M4 = 36, REG_M5 = 37, REG_M6 = 38, REG_M7 = 39,
};

// Motorola DSP56001 Machine-Code Instruction Representation (24-bit word format)
// Encoding layout (24-bit):
// [23..20] Opcode class:
//   0x0: Control / Branches / Loops (NOP, RTS, DO, ENDO, REP, JMP, JSR, Jcc, HALT)
//   0x1: Immediate 24-bit move (next P-word is 24-bit imm) or AGU LEA
//   0x2..0xF: Data ALU (bits [7..0]) + Parallel Move (bits [23..8])
struct Dsp56001 {
    // Harvard memory spaces (24-bit words)
    uint32_t p_mem[MEM_SIZE]{};
    uint32_t x_mem[MEM_SIZE]{};
    uint32_t y_mem[MEM_SIZE]{};

    // Data ALU registers
    uint32_t x0 = 0, x1 = 0;
    uint32_t y0 = 0, y1 = 0;
    int64_t a = 0; // 56-bit signed accumulator (sign-extended to int64_t)
    int64_t b = 0;

    // Address Generation Unit (AGU)
    uint16_t r[8]{};
    uint16_t n[8]{};
    uint16_t m[8]{};

    // Program Controller
    uint16_t pc = 0;
    uint16_t sr = 0;
    uint16_t la = 0;
    uint16_t lc = 0;
    uint8_t sp = 0;
    uint16_t ssh[16]{};
    uint16_t ssl[16]{};

    bool rep_active = false;
    uint16_t rep_count = 0;
    bool halted = false;

    uint64_t cycles = 0;
    uint64_t mac_ops = 0;
    uint64_t parallel_moves = 0;
    uint64_t limit_events = 0;

    void reset();

    // AGU helpers (dsp56k_agu.cpp)
    uint16_t aguUpdate(uint8_t reg_idx, int16_t offset) const;
    uint16_t evalEa(uint8_t ea_mode, uint8_t reg_idx, uint16_t imm_ea);

    // 56-bit Data ALU helpers (dsp56k_agu.cpp)
    static inline int64_t signExtend56(int64_t v) {
        return (v << 8) >> 8;
    }
    static inline int32_t signExtend24(uint32_t v) {
        return static_cast<int32_t>(v << 8) >> 8;
    }
    uint32_t readAccLimited(bool is_b, bool* limited_out = nullptr) const;
    void writeAcc24(bool is_b, uint32_t val24);
    uint32_t readReg24(uint8_t id);
    void writeReg24(uint8_t id, uint32_t val24);
    void updateCcr56(int64_t res, bool carry, bool overflow);
    void execAluOp(uint8_t alu_op);

    // Execution engine (dsp56k_exec.cpp)
    void step();
    uint64_t run(uint32_t max_cycles);

private:
    void pushStack(uint16_t hi, uint16_t lo);
    void popStack(uint16_t& hi, uint16_t& lo);
    bool evalCond(uint8_t cc) const;
    void execParallelMove(uint16_t pm_word);
    void execControlOp(uint32_t word);
};

// Vectorized SIMD128 audio post-processing & X/Y memory utilities
void simdPackStereo24To16(const uint32_t* x_buf, const uint32_t* y_buf, int16_t* stereo_out, uint32_t count);

// Assembled 24-bit DSP56001 benchmark programs (dsp56k_programs.cpp)
void loadAndRunFirProgram(Dsp56001& dsp, const int32_t* input_pcm, uint32_t len, uint32_t* out_x_off, uint32_t* out_len);
void loadAndRunBiquadProgram(Dsp56001& dsp, const int32_t* input_pcm, uint32_t len, uint32_t* out_y_off);
void loadAndRunFftProgram(Dsp56001& dsp, const int32_t* input_real, uint32_t n_pts);
void loadAndRunLmsProgram(Dsp56001& dsp, const int32_t* ref_sig, const int32_t* desired_sig, uint32_t len);

} // namespace dsp56k
