#include "dsp56k.hpp"
#include <string.h>

namespace dsp56k {

void Dsp56001::reset() {
    memset(p_mem, 0, sizeof(p_mem));
    memset(x_mem, 0, sizeof(x_mem));
    memset(y_mem, 0, sizeof(y_mem));
    x0 = x1 = y0 = y1 = 0;
    a = b = 0;
    for (int i = 0; i < 8; i++) {
        r[i] = 0;
        n[i] = 1;
        m[i] = 0xFFFF; // Linear addressing default
    }
    pc = 0;
    sr = 0;
    la = 0;
    lc = 0;
    sp = 0;
    memset(ssh, 0, sizeof(ssh));
    memset(ssl, 0, sizeof(ssl));
    rep_active = false;
    rep_count = 0;
    halted = false;
    cycles = 0;
    mac_ops = 0;
    parallel_moves = 0;
    limit_events = 0;
}

static inline uint16_t reverseBits16(uint16_t v) {
    uint16_t r = 0;
    for (int i = 0; i < 16; i++) {
        r = static_cast<uint16_t>((r << 1) | ((v >> i) & 1u));
    }
    return r;
}

uint16_t Dsp56001::aguUpdate(uint8_t reg_idx, int16_t offset) const {
    uint16_t rn = r[reg_idx & 7];
    uint16_t mn = m[reg_idx & 7];

    if (mn == 0xFFFFu) {
        // Linear arithmetic
        return static_cast<uint16_t>(rn + offset);
    }
    if (mn == 0x0000u) {
        // Reverse-carry (bit-reversed) addition for FFT butterfly addressing
        uint16_t r_rev = reverseBits16(rn);
        uint16_t n_rev = reverseBits16(static_cast<uint16_t>(offset));
        return reverseBits16(static_cast<uint16_t>(r_rev + n_rev));
    }

    // Modulo M arithmetic (0x0001 <= M <= 0x7FFF):
    // Find smallest power-of-2 block size 2^k >= M + 1
    uint32_t mod_len = static_cast<uint32_t>(mn) + 1u;
    uint32_t mask = 1u;
    while (mask < mod_len) {
        mask <<= 1;
    }
    mask -= 1u;
    uint32_t base = static_cast<uint32_t>(rn) & ~mask;
    int32_t rel = static_cast<int32_t>(rn & mask) + static_cast<int32_t>(offset);
    int32_t mlen = static_cast<int32_t>(mod_len);
    while (rel >= mlen) rel -= mlen;
    while (rel < 0) rel += mlen;
    return static_cast<uint16_t>(base | static_cast<uint32_t>(rel));
}

uint16_t Dsp56001::evalEa(uint8_t ea_mode, uint8_t reg_idx, uint16_t imm_ea) {
    uint8_t idx = reg_idx & 7;
    uint16_t ea = r[idx];
    switch (ea_mode & 7) {
        case 0: // (Rn)-Nn
            r[idx] = aguUpdate(idx, -static_cast<int16_t>(n[idx]));
            break;
        case 1: // (Rn)+Nn
            r[idx] = aguUpdate(idx, static_cast<int16_t>(n[idx]));
            break;
        case 2: // (Rn)-
            r[idx] = aguUpdate(idx, -1);
            break;
        case 3: // (Rn)+
            r[idx] = aguUpdate(idx, 1);
            break;
        case 4: // (Rn)
            break;
        case 5: // (Rn+Nn)
            ea = aguUpdate(idx, static_cast<int16_t>(n[idx]));
            break;
        case 6: // -(Rn)
            ea = aguUpdate(idx, -1);
            r[idx] = ea;
            break;
        case 7: // Absolute EA
            ea = imm_ea;
            break;
    }
    return ea & (MEM_SIZE - 1);
}

uint32_t Dsp56001::readAccLimited(bool is_b, bool* limited_out) const {
    int64_t val = is_b ? b : a;
    // Apply scaling mode S1/S0
    if (sr & MR_S0) {
        val <<= 1; // Scale up
    } else if (sr & MR_S1) {
        val >>= 1; // Scale down
    }
    val = signExtend56(val);

    // Check if value fits in signed 24-bit MSP (A1/B1) range [-0x800000 .. +0x7FFFFF] shifted by 24
    // In 56-bit accumulator, bits 55..47 must all be equal to avoid saturation!
    int64_t ext_bits = val >> 47;
    if (ext_bits != 0 && ext_bits != -1) {
        if (limited_out) *limited_out = true;
        return (val < 0) ? 0x800000u : 0x7FFFFFu;
    }
    if (limited_out) *limited_out = false;
    return static_cast<uint32_t>((val >> 24) & WORD24_MASK);
}

void Dsp56001::writeAcc24(bool is_b, uint32_t val24) {
    int64_t s = static_cast<int64_t>(signExtend24(val24));
    int64_t v = signExtend56(s << 24);
    if (is_b) b = v;
    else a = v;
}

uint32_t Dsp56001::readReg24(uint8_t id) {
    switch (id) {
        case REG_X0: return x0;
        case REG_X1: return x1;
        case REG_Y0: return y0;
        case REG_Y1: return y1;
        case REG_A0: return static_cast<uint32_t>(a & WORD24_MASK);
        case REG_B0: return static_cast<uint32_t>(b & WORD24_MASK);
        case REG_A2: return static_cast<uint32_t>((a >> 48) & 0xFFu);
        case REG_B2: return static_cast<uint32_t>((b >> 48) & 0xFFu);
        case REG_A1: return static_cast<uint32_t>((a >> 24) & WORD24_MASK);
        case REG_B1: return static_cast<uint32_t>((b >> 24) & WORD24_MASK);
        case REG_A:
        case REG_B: {
            bool lim = false;
            uint32_t res = readAccLimited(id == REG_B, &lim);
            if (lim) {
                sr |= CCR_L;
                limit_events++;
            }
            return res;
        }
        default:
            if (id >= REG_R0 && id < REG_R0 + 8) return r[id - REG_R0];
            if (id >= REG_N0 && id < REG_N0 + 8) return n[id - REG_N0];
            if (id >= REG_M0 && id < REG_M0 + 8) return m[id - REG_M0];
            return 0;
    }
}

void Dsp56001::writeReg24(uint8_t id, uint32_t val24) {
    val24 &= WORD24_MASK;
    switch (id) {
        case REG_X0: x0 = val24; break;
        case REG_X1: x1 = val24; break;
        case REG_Y0: y0 = val24; break;
        case REG_Y1: y1 = val24; break;
        case REG_A0: a = signExtend56((a & ~int64_t(WORD24_MASK)) | val24); break;
        case REG_B0: b = signExtend56((b & ~int64_t(WORD24_MASK)) | val24); break;
        case REG_A2: a = signExtend56((a & ((int64_t(1) << 48) - 1)) | (int64_t(val24 & 0xFFu) << 48)); break;
        case REG_B2: b = signExtend56((b & ((int64_t(1) << 48) - 1)) | (int64_t(val24 & 0xFFu) << 48)); break;
        case REG_A1: a = signExtend56((a & ~(int64_t(WORD24_MASK) << 24)) | (int64_t(val24) << 24)); break;
        case REG_B1: b = signExtend56((b & ~(int64_t(WORD24_MASK) << 24)) | (int64_t(val24) << 24)); break;
        case REG_A:  writeAcc24(false, val24); break;
        case REG_B:  writeAcc24(true, val24); break;
        default:
            if (id >= REG_R0 && id < REG_R0 + 8) r[id - REG_R0] = static_cast<uint16_t>(val24);
            else if (id >= REG_N0 && id < REG_N0 + 8) n[id - REG_N0] = static_cast<uint16_t>(val24);
            else if (id >= REG_M0 && id < REG_M0 + 8) m[id - REG_M0] = static_cast<uint16_t>(val24);
            break;
    }
}

void Dsp56001::updateCcr56(int64_t res, bool carry, bool overflow) {
    uint16_t ccr = sr & 0xFF00u;
    if (sr & CCR_L) ccr |= CCR_L;
    if (sr & CCR_S) ccr |= CCR_S;
    if (carry) ccr |= CCR_C;
    if (overflow) {
        ccr |= CCR_V;
        ccr |= CCR_L;
    }
    if (res == 0) ccr |= CCR_Z;
    if (res < 0) ccr |= CCR_N;

    // Extension bit E: cleared if bits 55..47 are all identical
    int64_t ext = res >> 47;
    if (ext != 0 && ext != -1) {
        ccr |= CCR_E;
    }
    // Unnormalized bit U: bits 47 and 46 are equal
    uint64_t ures = static_cast<uint64_t>(res);
    if (((ures >> 47) & 1u) == ((ures >> 46) & 1u)) {
        ccr |= CCR_U;
    }
    sr = ccr;
}

static inline int64_t mulFrac24x24(uint32_t u, uint32_t v) {
    int64_t su = Dsp56001::signExtend24(u);
    int64_t sv = Dsp56001::signExtend24(v);
    // 24-bit Q1.23 * Q1.23 -> shift left 1 into 56-bit Q9.47 fractional accumulator
    return (su * sv) << 1;
}

void Dsp56001::execAluOp(uint8_t op) {
    if (op == 0x00) {
        return; // MOVE only (no ALU operation)
    }

    // Standard DSP56001 Data ALU opcode table (bits [7..0])
    bool dst_b = (op & 0x08u) != 0;
    int64_t& dst = dst_b ? b : a;
    int64_t src_other = dst_b ? a : b;

    if (op >= 0x80u) {
        // Multiply / MAC family: bit7=1
        // [6]=negate, [5..4]=pair (00: X0,Y0; 01: X0,Y1; 10: X1,Y0; 11: X1,Y1)
        // [2]=accumulate (MAC vs MPY), [0]=round (R)
        uint32_t op1 = (op & 0x20u) ? x1 : x0;
        uint32_t op2 = (op & 0x10u) ? y1 : y0;
        int64_t prod = mulFrac24x24(op1, op2);
        if (op & 0x40u) prod = -prod;
        int64_t res = (op & 0x04u) ? (dst + prod) : prod;
        if (op & 0x01u) {
            // Convergent rounding at bit 23->24
            int64_t low = res & WORD24_MASK;
            res = (res + 0x800000LL) & ~int64_t(WORD24_MASK);
            if (low == 0x800000LL) {
                res &= ~int64_t(1LL << 24);
            }
        }
        dst = signExtend56(res);
        mac_ops++;
        updateCcr56(dst, false, false);
        return;
    }

    switch (op) {
        case 0x10: case 0x18: // ADD B,A / ADD A,B
            dst = signExtend56(dst + src_other);
            updateCcr56(dst, false, false);
            break;
        case 0x11: case 0x19: // SUB B,A / SUB A,B
            dst = signExtend56(dst - src_other);
            updateCcr56(dst, false, false);
            break;
        case 0x12: case 0x1A: // ADD X0,A / ADD X0,B
            dst = signExtend56(dst + (int64_t(signExtend24(x0)) << 24));
            updateCcr56(dst, false, false);
            break;
        case 0x13: case 0x1B: // CLR A / CLR B
            dst = 0;
            updateCcr56(0, false, false);
            break;
        case 0x14: case 0x1C: // RND A / RND B (convergent rounding)
        {
            int64_t low = dst & WORD24_MASK;
            int64_t rval = (dst + 0x800000LL) & ~int64_t(WORD24_MASK);
            if (low == 0x800000LL) {
                rval &= ~int64_t(1LL << 24);
            }
            dst = signExtend56(rval);
            updateCcr56(dst, false, false);
            break;
        }
        case 0x15: case 0x1D: // NEG A / NEG B
            dst = signExtend56(-dst);
            updateCcr56(dst, false, false);
            break;
        case 0x16: case 0x1E: // ABS A / ABS B
            if (dst < 0) dst = signExtend56(-dst);
            updateCcr56(dst, false, false);
            break;
        case 0x17: case 0x1F: // TST A / TST B
            updateCcr56(dst, false, false);
            break;
        case 0x20: case 0x28: // ASL A / ASL B
        {
            bool c = ((dst >> 55) & 1) != 0;
            dst = signExtend56(dst << 1);
            updateCcr56(dst, c, false);
            break;
        }
        case 0x21: case 0x29: // ASR A / ASR B
        {
            bool c = (dst & 1) != 0;
            dst = signExtend56(dst >> 1);
            updateCcr56(dst, c, false);
            break;
        }
        case 0x22: case 0x2A: // CMP B,A / CMP A,B
        {
            int64_t diff = signExtend56(dst - src_other);
            updateCcr56(diff, false, false);
            break;
        }
        case 0x23: case 0x2B: // SUB X0,A / SUB X0,B
            dst = signExtend56(dst - (int64_t(signExtend24(x0)) << 24));
            updateCcr56(dst, false, false);
            break;
        case 0x24: case 0x2C: // ADD Y0,A / ADD Y0,B
            dst = signExtend56(dst + (int64_t(signExtend24(y0)) << 24));
            updateCcr56(dst, false, false);
            break;
        case 0x25: case 0x2D: // SUB Y0,A / SUB Y0,B
            dst = signExtend56(dst - (int64_t(signExtend24(y0)) << 24));
            updateCcr56(dst, false, false);
            break;
        case 0x26: case 0x2E: // ADD X1,A / ADD X1,B
            dst = signExtend56(dst + (int64_t(signExtend24(x1)) << 24));
            updateCcr56(dst, false, false);
            break;
        case 0x27: case 0x2F: // TFR B,A / TFR A,B
            dst = src_other;
            updateCcr56(dst, false, false);
            break;
        case 0x30: case 0x38: // ASR4 A / ASR4 B (4-bit shift right)
            dst = signExtend56(dst >> 4);
            updateCcr56(dst, false, false);
            break;
        case 0x31: case 0x39: // ASL4 A / ASL4 B (4-bit shift left)
            dst = signExtend56(dst << 4);
            updateCcr56(dst, false, false);
            break;
        default:
            break;
    }
}

} // namespace dsp56k
