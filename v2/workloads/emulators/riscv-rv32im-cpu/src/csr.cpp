#include "csr.hpp"

namespace rv32 {

void CsrFile::reset() {
    mstatus  = 0x00001800u; // MPP = 3 (M-mode)
    misa     = 0x40001100u; // RV32IM
    mie      = 0;
    mtvec    = 0;
    mscratch = 0;
    mepc     = 0;
    mcause   = 0;
    mtval    = 0;
    mip      = 0;
    mcycle   = 0;
    minstret = 0;
    trap_count = 0;
}

bool CsrFile::read(uint16_t addr, uint32_t& out) const {
    switch (addr) {
        case CSR_MSTATUS:   out = mstatus; return true;
        case CSR_MISA:      out = misa; return true;
        case CSR_MIE:       out = mie; return true;
        case CSR_MTVEC:     out = mtvec; return true;
        case CSR_MSCRATCH:  out = mscratch; return true;
        case CSR_MEPC:      out = mepc; return true;
        case CSR_MCAUSE:    out = mcause; return true;
        case CSR_MTVAL:     out = mtval; return true;
        case CSR_MIP:       out = mip; return true;
        case CSR_MCYCLE:    out = static_cast<uint32_t>(mcycle); return true;
        case CSR_MCYCLEH:   out = static_cast<uint32_t>(mcycle >> 32); return true;
        case CSR_MINSTRET:  out = static_cast<uint32_t>(minstret); return true;
        case CSR_MINSTRETH: out = static_cast<uint32_t>(minstret >> 32); return true;
        case CSR_MHARTID:   out = 0; return true;
        default: return false;
    }
}

bool CsrFile::write(uint16_t addr, uint32_t val) {
    switch (addr) {
        case CSR_MSTATUS:
            // Preserve MIE (bit 3), MPIE (bit 7), MPP (bits 12:11)
            mstatus = (val & 0x00001888u) | 0x00001800u;
            return true;
        case CSR_MISA:
            return true; // WARL read-only in RV32IM core
        case CSR_MIE:
            mie = val;
            return true;
        case CSR_MTVEC:
            mtvec = val & ~2u; // direct or vectored (mode 0 or 1)
            return true;
        case CSR_MSCRATCH:
            mscratch = val;
            return true;
        case CSR_MEPC:
            mepc = val & ~3u;
            return true;
        case CSR_MCAUSE:
            mcause = val;
            return true;
        case CSR_MTVAL:
            mtval = val;
            return true;
        case CSR_MIP:
            mip = val;
            return true;
        default:
            return false;
    }
}

uint32_t CsrFile::enter_trap(uint32_t pc, uint32_t cause, uint32_t tval) {
    mepc = pc;
    mcause = cause;
    mtval = tval;
    // Save MIE into MPIE (bit 7), clear MIE (bit 3), set MPP = 3 (M-mode)
    uint32_t mie_bit = (mstatus >> 3) & 1u;
    mstatus = (mstatus & ~0x00001888u) | (mie_bit << 7) | 0x00001800u;
    trap_count++;

    uint32_t base = mtvec & ~3u;
    if ((mtvec & 3u) == 1u && (cause & 0x80000000u) != 0u) {
        return base + ((cause & 0x7FFFFFFFu) << 2);
    }
    return base;
}

uint32_t CsrFile::mret() {
    // Restore MPIE -> MIE, set MPIE = 1
    uint32_t mpie = (mstatus >> 7) & 1u;
    mstatus = (mstatus & ~0x00001888u) | (mpie << 3) | (1u << 7) | 0x00001800u;
    return mepc;
}

} // namespace rv32
