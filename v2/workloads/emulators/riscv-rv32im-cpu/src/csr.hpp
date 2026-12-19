#pragma once
#include <stdint.h>

namespace rv32 {

// Standard RISC-V M-mode CSR addresses
static constexpr uint16_t CSR_MSTATUS  = 0x300;
static constexpr uint16_t CSR_MISA     = 0x301;
static constexpr uint16_t CSR_MIE      = 0x304;
static constexpr uint16_t CSR_MTVEC    = 0x305;
static constexpr uint16_t CSR_MSCRATCH = 0x340;
static constexpr uint16_t CSR_MEPC     = 0x341;
static constexpr uint16_t CSR_MCAUSE   = 0x342;
static constexpr uint16_t CSR_MTVAL    = 0x343;
static constexpr uint16_t CSR_MIP      = 0x344;
static constexpr uint16_t CSR_MCYCLE   = 0xB00;
static constexpr uint16_t CSR_MINSTRET = 0xB02;
static constexpr uint16_t CSR_MCYCLEH  = 0xB80;
static constexpr uint16_t CSR_MINSTRETH = 0xB82;
static constexpr uint16_t CSR_MHARTID  = 0xF14;

// Exception cause codes
static constexpr uint32_t CAUSE_ILLEGAL_INSN = 2u;
static constexpr uint32_t CAUSE_BREAKPOINT   = 3u;
static constexpr uint32_t CAUSE_MISALIGN_LD  = 4u;
static constexpr uint32_t CAUSE_MISALIGN_ST  = 6u;
static constexpr uint32_t CAUSE_ECALL_M      = 11u;

struct CsrFile {
    uint32_t mstatus  = 0x00001800u; // MPP = M-mode (3)
    uint32_t misa     = 0x40001100u; // RV32IM
    uint32_t mie      = 0;
    uint32_t mtvec    = 0;
    uint32_t mscratch = 0;
    uint32_t mepc     = 0;
    uint32_t mcause   = 0;
    uint32_t mtval    = 0;
    uint32_t mip      = 0;
    uint64_t mcycle   = 0;
    uint64_t minstret = 0;
    uint32_t trap_count = 0;

    void reset();
    bool read(uint16_t addr, uint32_t& out) const;
    bool write(uint16_t addr, uint32_t val);

    uint32_t enter_trap(uint32_t pc, uint32_t cause, uint32_t tval);
    uint32_t mret();
};

} // namespace rv32
