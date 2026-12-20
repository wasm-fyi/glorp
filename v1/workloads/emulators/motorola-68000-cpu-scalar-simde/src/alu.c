#include "m68k.h"

static inline uint32_t sz_mask(uint32_t size) {
    if (size == SZ_B) return 0xFFu;
    if (size == SZ_W) return 0xFFFFu;
    return 0xFFFFFFFFu;
}

static inline uint32_t sz_msb(uint32_t size) {
    if (size == SZ_B) return 0x80u;
    if (size == SZ_W) return 0x8000u;
    return 0x80000000u;
}

int m68k_cond(const M68K *cpu, uint32_t cc) {
    int c = (cpu->sr & SR_C) != 0;
    int v = (cpu->sr & SR_V) != 0;
    int z = (cpu->sr & SR_Z) != 0;
    int n = (cpu->sr & SR_N) != 0;
    switch (cc & 0xFu) {
    case 0x0: return 1;                 // T
    case 0x1: return 0;                 // F
    case 0x2: return !c && !z;          // HI
    case 0x3: return c || z;            // LS
    case 0x4: return !c;                // CC / HS
    case 0x5: return c;                 // CS / LO
    case 0x6: return !z;                // NE
    case 0x7: return z;                 // EQ
    case 0x8: return !v;                // VC
    case 0x9: return v;                 // VS
    case 0xA: return !n;                // PL
    case 0xB: return n;                 // MI
    case 0xC: return n == v;            // GE
    case 0xD: return n != v;            // LT
    case 0xE: return !z && (n == v);    // GT
    default:  return z || (n != v);     // LE
    }
}

void m68k_set_nz(M68K *cpu, uint32_t val, uint32_t size) {
    uint32_t m = sz_mask(size);
    uint32_t msb = sz_msb(size);
    val &= m;
    cpu->sr &= (uint16_t)~(SR_N | SR_Z | SR_V | SR_C);
    if (val == 0) cpu->sr |= SR_Z;
    if (val & msb) cpu->sr |= SR_N;
}

uint32_t m68k_add(M68K *cpu, uint32_t dst, uint32_t src, uint32_t size, int with_x) {
    uint32_t m = sz_mask(size);
    uint32_t msb = sz_msb(size);
    uint64_t a = dst & m;
    uint64_t b = src & m;
    uint64_t x = (with_x && (cpu->sr & SR_X)) ? 1u : 0u;
    uint64_t sum = a + b + x;
    uint32_t res = (uint32_t)(sum & m);

    uint16_t flags = 0;
    if (sum > m) flags |= (SR_C | SR_X);
    if ((~(a ^ b) & (a ^ res)) & msb) flags |= SR_V;
    if (res & msb) flags |= SR_N;
    if (with_x) {
        // ADDX: Z is cleared if non-zero, otherwise unchanged!
        if (res == 0 && (cpu->sr & SR_Z)) flags |= SR_Z;
    } else {
        if (res == 0) flags |= SR_Z;
    }
    cpu->sr = (uint16_t)((cpu->sr & ~SR_CCR) | flags);
    return res;
}

uint32_t m68k_sub(M68K *cpu, uint32_t dst, uint32_t src, uint32_t size, int with_x, int set_x) {
    uint32_t m = sz_mask(size);
    uint32_t msb = sz_msb(size);
    uint64_t a = dst & m;
    uint64_t b = src & m;
    uint64_t x = (with_x && (cpu->sr & SR_X)) ? 1u : 0u;
    uint64_t diff = a - b - x;
    uint32_t res = (uint32_t)(diff & m);

    uint16_t flags = set_x ? 0 : (cpu->sr & SR_X);
    if (b + x > a) {
        flags |= SR_C;
        if (set_x) flags |= SR_X;
    }
    if (((a ^ b) & (a ^ res)) & msb) flags |= SR_V;
    if (res & msb) flags |= SR_N;
    if (with_x) {
        if (res == 0 && (cpu->sr & SR_Z)) flags |= SR_Z;
    } else {
        if (res == 0) flags |= SR_Z;
    }
    cpu->sr = (uint16_t)((cpu->sr & ~SR_CCR) | flags);
    return res;
}

// Exact MC68000 packed BCD Addition with Extend (ABCD):
//   - Adjusts low nibble (+6 if > 9 or half-carry) and high nibble (+0x60 if > 0x99 or carry)
//   - Sets C and X on decimal carry
//   - Z is sticky: cleared if result != 0, UNCHANGED if result == 0!
uint8_t m68k_abcd(M68K *cpu, uint8_t dst, uint8_t src) {
    cpu->bcd_count++;
    uint32_t x = (cpu->sr & SR_X) ? 1u : 0u;
    uint32_t lo = (dst & 0x0Fu) + (src & 0x0Fu) + x;
    uint32_t hi = (dst & 0xF0u) + (src & 0xF0u);
    uint32_t raw = hi + lo;
    uint32_t corf = 0;
    if (lo > 9u) corf += 6u;
    uint32_t tmp = raw + corf;
    uint32_t carry = 0;
    if (tmp > 0x99u) {
        tmp += 0x60u;
        carry = 1u;
    }
    uint8_t res = (uint8_t)(tmp & 0xFFu);
    uint16_t z_keep = (res == 0) ? (cpu->sr & SR_Z) : 0;
    uint16_t flags = z_keep;
    if (carry) flags |= (SR_C | SR_X);
    if (res & 0x80u) flags |= SR_N;
    if ((~raw & tmp) & 0x80u) flags |= SR_V;
    cpu->sr = (uint16_t)((cpu->sr & ~SR_CCR) | flags);
    return res;
}

// Exact MC68000 packed BCD Subtraction with Extend (SBCD / NBCD):
uint8_t m68k_sbcd(M68K *cpu, uint8_t dst, uint8_t src) {
    cpu->bcd_count++;
    uint32_t x = (cpu->sr & SR_X) ? 1u : 0u;
    int32_t lo = (int32_t)(dst & 0x0Fu) - (int32_t)(src & 0x0Fu) - (int32_t)x;
    int32_t hi = (int32_t)(dst & 0xF0u) - (int32_t)(src & 0xF0u);
    int32_t raw = hi + lo;
    int32_t corf = 0;
    if (lo < 0) corf -= 6;
    int32_t tmp = raw + corf;
    int borrow = 0;
    if (tmp < 0) {
        tmp -= 0x60;
        borrow = 1;
    }
    uint8_t res = (uint8_t)(tmp & 0xFF);
    uint16_t z_keep = (res == 0) ? (cpu->sr & SR_Z) : 0;
    uint16_t flags = z_keep;
    if (borrow) flags |= (SR_C | SR_X);
    if (res & 0x80u) flags |= SR_N;
    if ((raw & ~tmp) & 0x80) flags |= SR_V;
    cpu->sr = (uint16_t)((cpu->sr & ~SR_CCR) | flags);
    return res;
}

// MC68000 Shift & Rotate engine:
// type: 0=ASx, 1=LSx, 2=ROXx, 3=ROx
uint32_t m68k_shift(M68K *cpu, uint32_t val, uint32_t size, uint32_t type, uint32_t dir_left, uint32_t count) {
    uint32_t bits = size * 8u;
    uint32_t mask = sz_mask(size);
    uint32_t msb  = sz_msb(size);
    uint32_t v = val & mask;
    uint32_t x_flag = (cpu->sr & SR_X) ? 1u : 0u;
    uint32_t c_flag = 0;
    uint32_t v_flag = 0;

    count &= 63u;
    if (count == 0) {
        c_flag = (type == 2u) ? x_flag : 0u;
    } else {
        for (uint32_t i = 0; i < count; i++) {
            if (dir_left) {
                uint32_t out = (v & msb) ? 1u : 0u;
                c_flag = out;
                if (type == 0u) { // ASL
                    uint32_t next = (v << 1) & mask;
                    if (((v ^ next) & msb) != 0) v_flag = 1u;
                    v = next;
                    x_flag = out;
                } else if (type == 1u) { // LSL
                    v = (v << 1) & mask;
                    x_flag = out;
                } else if (type == 2u) { // ROXL
                    v = ((v << 1) | x_flag) & mask;
                    x_flag = out;
                } else { // ROL
                    v = ((v << 1) | out) & mask;
                }
            } else {
                uint32_t out = v & 1u;
                c_flag = out;
                if (type == 0u) { // ASR
                    uint32_t sign = v & msb;
                    v = (v >> 1) | sign;
                    x_flag = out;
                } else if (type == 1u) { // LSR
                    v = v >> 1;
                    x_flag = out;
                } else if (type == 2u) { // ROXR
                    v = (v >> 1) | (x_flag << (bits - 1u));
                    x_flag = out;
                } else { // ROR
                    v = (v >> 1) | (out << (bits - 1u));
                }
            }
        }
    }

    uint16_t flags = 0;
    if (x_flag) flags |= SR_X;
    if (c_flag) flags |= SR_C;
    if (v_flag) flags |= SR_V;
    if (v == 0) flags |= SR_Z;
    if (v & msb) flags |= SR_N;
    cpu->sr = (uint16_t)((cpu->sr & ~SR_CCR) | flags);
    return v;
}
