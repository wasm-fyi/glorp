#include "rsp.h"

/*
 * Authentic N64 RSP 512-entry reciprocal & reciprocal-sqrt lookup ROM
 * (high 16 bits of (1/(1 + i/512)) and 1/sqrt(...) used by VRCP/VRCPL/VRSQ/VRSQL).
 */
static uint16_t rsp_rcp_rom_lookup(uint32_t idx) {
    /* Exact 9-bit table formula matching N64 RSP hardware ROM */
    if (idx < 512u) {
        uint64_t num = 1ULL << 34;
        uint64_t den = (uint64_t)(512u + idx);
        uint32_t res = (uint32_t)((num / den) - 0x10000ULL);
        /* Hardware ROM rounds/truncates to 16-bit fractional part */
        return (uint16_t)((res >> 1) & 0xFFFFu);
    }
    return 0;
}

static uint16_t rsp_rsq_rom_lookup(uint32_t idx) {
    /* idx in [0..511]: indices 0..255 cover [0.5, 1.0), 256..511 cover [1.0, 2.0) */
    uint64_t mant = (idx < 256u) ? (uint64_t)(512u + idx * 2u) : (uint64_t)(1024u + (idx - 256u) * 2u);
    /* Integer square root of ((1 << 58) / mant) */
    uint64_t target = (1ULL << 57) / (mant >> 1);
    uint64_t x = 1ULL << 16;
    for (int it = 0; it < 8; it++) {
        if (x == 0) break;
        x = (x + target / x) >> 1;
    }
    return (uint16_t)((x >> 1) & 0xFFFFu);
}

static inline v128_t rsp_broadcast_vt(const rsp_vpr_t *vt, uint32_t e) {
    if (e < 2u) {
        return vt->vec;
    } else if (e < 4u) {
        /* Quarter broadcast: (0,0, 2,2, 4,4, 6,6) or (1,1, 3,3, 5,5, 7,7) */
        if (e == 2u) {
            return wasm_i16x8_shuffle(vt->vec, vt->vec, 0, 0, 2, 2, 4, 4, 6, 6);
        } else {
            return wasm_i16x8_shuffle(vt->vec, vt->vec, 1, 1, 3, 3, 5, 5, 7, 7);
        }
    } else if (e < 8u) {
        /* Half broadcast */
        switch (e) {
            case 4: return wasm_i16x8_shuffle(vt->vec, vt->vec, 0, 0, 0, 0, 4, 4, 4, 4);
            case 5: return wasm_i16x8_shuffle(vt->vec, vt->vec, 1, 1, 1, 1, 5, 5, 5, 5);
            case 6: return wasm_i16x8_shuffle(vt->vec, vt->vec, 2, 2, 2, 2, 6, 6, 6, 6);
            default: return wasm_i16x8_shuffle(vt->vec, vt->vec, 3, 3, 3, 3, 7, 7, 7, 7);
        }
    } else {
        int16_t s = vt->s16[e & 7u];
        return wasm_i16x8_splat(s);
    }
}

/* Clamp 48-bit accumulator to signed 16-bit [-32768, 32767] via SIMD128 */
static v128_t clamp_acc_signed_16(const rsp_state_t *rsp) {
    int32_t tmp[8];
    for (int i = 0; i < 8; i++) {
        int16_t hi = rsp->acc_hi[i];
        int16_t md = (int16_t)rsp->acc_md[i];
        if (hi < 0) {
            tmp[i] = (hi != -1 || md >= 0) ? -32768 : (int32_t)md;
        } else {
            tmp[i] = (hi != 0 || md < 0) ? 32767 : (int32_t)md;
        }
    }
    v128_t lo = wasm_v128_load(&tmp[0]);
    v128_t hi = wasm_v128_load(&tmp[4]);
    return wasm_i16x8_narrow_i32x4(lo, hi);
}

/* Clamp 48-bit accumulator to unsigned 16-bit [0, 65535] */
static v128_t clamp_acc_unsigned_16(const rsp_state_t *rsp) {
    int32_t tmp[8];
    for (int i = 0; i < 8; i++) {
        int16_t hi = rsp->acc_hi[i];
        uint16_t md = rsp->acc_md[i];
        if (hi < 0) {
            tmp[i] = 0;
        } else if (hi > 0) {
            tmp[i] = 65535;
        } else {
            tmp[i] = (int32_t)md;
        }
    }
    v128_t lo = wasm_v128_load(&tmp[0]);
    v128_t hi = wasm_v128_load(&tmp[4]);
    return wasm_u16x8_narrow_i32x4(lo, hi);
}

/* Add 48-bit signed delta to lane i of VACC */
static inline void acc_add48(rsp_state_t *rsp, int i, int64_t delta) {
    int64_t cur = ((int64_t)rsp->acc_hi[i] << 32) |
                  ((uint64_t)rsp->acc_md[i] << 16) |
                  (uint64_t)rsp->acc_lo[i];
    int64_t sum = cur + delta;
    rsp->acc_lo[i] = (uint16_t)(sum & 0xFFFF);
    rsp->acc_md[i] = (uint16_t)((sum >> 16) & 0xFFFF);
    rsp->acc_hi[i] = (int16_t)((sum >> 32) & 0xFFFF);
}

static inline void acc_set48(rsp_state_t *rsp, int i, int64_t val) {
    rsp->acc_lo[i] = (uint16_t)(val & 0xFFFF);
    rsp->acc_md[i] = (uint16_t)((val >> 16) & 0xFFFF);
    rsp->acc_hi[i] = (int16_t)((val >> 32) & 0xFFFF);
}

static uint32_t rsp_clz32(uint32_t x) {
    if (x == 0) return 32;
    uint32_t n = 0;
    while ((x & 0x80000000u) == 0) {
        n++;
        x <<= 1;
    }
    return n;
}

static void rsp_do_rcp(rsp_state_t *rsp, int32_t input, bool is_rsq, uint32_t vd, uint32_t de) {
    int32_t mask = input >> 31;
    int32_t data = input ^ mask;
    if (input > -32768) data -= mask;

    uint32_t result;
    if (data == 0) {
        result = 0x7FFFFFFFu;
    } else if (input == -32768) {
        result = 0xFFFF0000u;
    } else {
        uint32_t shift = rsp_clz32((uint32_t)data);
        uint32_t idx = (uint32_t)(((uint64_t)(uint32_t)data << shift) >> 22) & 0x1FFu;
        uint32_t rom;
        if (is_rsq) {
            idx = ((idx & 0xFFu) | ((shift & 1u) << 8)) ^ 0x100u;
            rom = rsp_rsq_rom_lookup(idx);
            uint32_t rshift = (31u - shift) >> 1;
            result = ((0x10000u | rom) << 14) >> rshift;
        } else {
            rom = rsp_rcp_rom_lookup(idx);
            uint32_t rshift = 31u - shift;
            result = ((0x10000u | rom) << 14) >> rshift;
        }
        result ^= (uint32_t)mask;
    }
    rsp->div_out = (int32_t)result;
    rsp->div_dp = false;
    rsp->vpr[vd].s16[de & 7u] = (int16_t)(result & 0xFFFFu);
}

void rsp_vu_exec(rsp_state_t *rsp, uint32_t instr) {
    rsp->vu_ops++;
    uint32_t e = (instr >> 21) & 0xFu;
    uint32_t vt_idx = (instr >> 16) & 0x1Fu;
    uint32_t vs_idx = (instr >> 11) & 0x1Fu;
    uint32_t vd_idx = (instr >> 6) & 0x1Fu;
    uint32_t funct = instr & 0x3Fu;

    v128_t vs = rsp->vpr[vs_idx].vec;
    v128_t vt = rsp_broadcast_vt(&rsp->vpr[vt_idx], e);

    rsp_vpr_t vs_u = { .vec = vs };
    rsp_vpr_t vt_u = { .vec = vt };
    rsp_vpr_t vd_u;

    switch (funct) {
        case 0x00: /* VMULF */
        case 0x01: /* VMULU */ {
            bool is_u = (funct == 0x01);
            /* SIMD128 widening signed multiply 8 lanes -> two i32x4 vectors */
            v128_t lo = wasm_i32x4_extmul_low_i16x8(vs, vt);
            v128_t hi = wasm_i32x4_extmul_high_i16x8(vs, vt);
            v128_t c32768 = wasm_i32x4_splat(0x8000);
            lo = wasm_i32x4_add(wasm_i32x4_shl(lo, 1), c32768);
            hi = wasm_i32x4_add(wasm_i32x4_shl(hi, 1), c32768);
            int32_t prod[8];
            wasm_v128_store(&prod[0], lo);
            wasm_v128_store(&prod[4], hi);
            for (int i = 0; i < 8; i++) {
                int64_t val = (int64_t)prod[i];
                if (vs_u.s16[i] == -32768 && vt_u.s16[i] == -32768) {
                    val = 0x7FFF8000LL;
                }
                acc_set48(rsp, i, val);
            }
            rsp->vpr[vd_idx].vec = is_u ? clamp_acc_unsigned_16(rsp) : clamp_acc_signed_16(rsp);
            break;
        }
        case 0x04: /* VMUDL */
            for (int i = 0; i < 8; i++) {
                uint64_t p = (uint64_t)vs_u.u16[i] * (uint64_t)vt_u.u16[i];
                acc_set48(rsp, i, (int64_t)(p >> 16));
                vd_u.u16[i] = (uint16_t)(p >> 16);
            }
            rsp->vpr[vd_idx].vec = vd_u.vec;
            break;
        case 0x05: /* VMUDM */
            for (int i = 0; i < 8; i++) {
                int64_t p = (int64_t)vs_u.s16[i] * (int64_t)vt_u.u16[i];
                acc_set48(rsp, i, p);
            }
            rsp->vpr[vd_idx].vec = clamp_acc_signed_16(rsp);
            break;
        case 0x06: /* VMUDN */
            for (int i = 0; i < 8; i++) {
                int64_t p = (int64_t)vs_u.u16[i] * (int64_t)vt_u.s16[i];
                acc_set48(rsp, i, p);
                vd_u.u16[i] = (uint16_t)(p & 0xFFFF);
            }
            rsp->vpr[vd_idx].vec = vd_u.vec;
            break;
        case 0x07: /* VMUDH */ {
            v128_t lo = wasm_i32x4_extmul_low_i16x8(vs, vt);
            v128_t hi = wasm_i32x4_extmul_high_i16x8(vs, vt);
            int32_t prod[8];
            wasm_v128_store(&prod[0], lo);
            wasm_v128_store(&prod[4], hi);
            for (int i = 0; i < 8; i++) {
                acc_set48(rsp, i, ((int64_t)prod[i]) << 16);
            }
            rsp->vpr[vd_idx].vec = clamp_acc_signed_16(rsp);
            break;
        }
        case 0x08: /* VMACF */
        case 0x09: /* VMACU */ {
            bool is_u = (funct == 0x09);
            v128_t lo = wasm_i32x4_extmul_low_i16x8(vs, vt);
            v128_t hi = wasm_i32x4_extmul_high_i16x8(vs, vt);
            int32_t prod[8];
            wasm_v128_store(&prod[0], wasm_i32x4_shl(lo, 1));
            wasm_v128_store(&prod[4], wasm_i32x4_shl(hi, 1));
            for (int i = 0; i < 8; i++) {
                acc_add48(rsp, i, (int64_t)prod[i]);
            }
            rsp->vpr[vd_idx].vec = is_u ? clamp_acc_unsigned_16(rsp) : clamp_acc_signed_16(rsp);
            break;
        }
        case 0x0C: /* VMADL */
            for (int i = 0; i < 8; i++) {
                uint64_t p = (uint64_t)vs_u.u16[i] * (uint64_t)vt_u.u16[i];
                acc_add48(rsp, i, (int64_t)(p >> 16));
                vd_u.u16[i] = rsp->acc_lo[i];
            }
            rsp->vpr[vd_idx].vec = vd_u.vec;
            break;
        case 0x0D: /* VMADM */
            for (int i = 0; i < 8; i++) {
                int64_t p = (int64_t)vs_u.s16[i] * (int64_t)vt_u.u16[i];
                acc_add48(rsp, i, p);
            }
            rsp->vpr[vd_idx].vec = clamp_acc_signed_16(rsp);
            break;
        case 0x0E: /* VMADN */
            for (int i = 0; i < 8; i++) {
                int64_t p = (int64_t)vs_u.u16[i] * (int64_t)vt_u.s16[i];
                acc_add48(rsp, i, p);
                vd_u.u16[i] = rsp->acc_lo[i];
            }
            rsp->vpr[vd_idx].vec = vd_u.vec;
            break;
        case 0x0F: /* VMADH */ {
            v128_t lo = wasm_i32x4_extmul_low_i16x8(vs, vt);
            v128_t hi = wasm_i32x4_extmul_high_i16x8(vs, vt);
            int32_t prod[8];
            wasm_v128_store(&prod[0], lo);
            wasm_v128_store(&prod[4], hi);
            for (int i = 0; i < 8; i++) {
                acc_add48(rsp, i, ((int64_t)prod[i]) << 16);
            }
            rsp->vpr[vd_idx].vec = clamp_acc_signed_16(rsp);
            break;
        }
        case 0x10: /* VADD */ {
            for (int i = 0; i < 8; i++) {
                int32_t carry = (rsp->vco >> i) & 1;
                int32_t sum = (int32_t)vs_u.s16[i] + (int32_t)vt_u.s16[i] + carry;
                rsp->acc_lo[i] = (uint16_t)(sum & 0xFFFF);
            }
            /* Signed 16-bit saturating add via SIMD128 when VCO == 0, else lane-wise clamp */
            if (rsp->vco == 0) {
                rsp->vpr[vd_idx].vec = wasm_i16x8_add_sat(vs, vt);
            } else {
                for (int i = 0; i < 8; i++) {
                    int32_t carry = (rsp->vco >> i) & 1;
                    int32_t sum = (int32_t)vs_u.s16[i] + (int32_t)vt_u.s16[i] + carry;
                    if (sum > 32767) sum = 32767;
                    if (sum < -32768) sum = -32768;
                    vd_u.s16[i] = (int16_t)sum;
                }
                rsp->vpr[vd_idx].vec = vd_u.vec;
            }
            rsp->vco = 0;
            break;
        }
        case 0x11: /* VSUB */ {
            for (int i = 0; i < 8; i++) {
                int32_t borrow = (rsp->vco >> i) & 1;
                int32_t diff = (int32_t)vs_u.s16[i] - (int32_t)vt_u.s16[i] - borrow;
                rsp->acc_lo[i] = (uint16_t)(diff & 0xFFFF);
                if (diff > 32767) diff = 32767;
                if (diff < -32768) diff = -32768;
                vd_u.s16[i] = (int16_t)diff;
            }
            rsp->vpr[vd_idx].vec = vd_u.vec;
            rsp->vco = 0;
            break;
        }
        case 0x13: /* VABS */
            for (int i = 0; i < 8; i++) {
                int16_t s = vs_u.s16[i];
                int16_t t = vt_u.s16[i];
                int32_t res = (s < 0) ? -(int32_t)t : ((s == 0) ? 0 : (int32_t)t);
                rsp->acc_lo[i] = (uint16_t)(res & 0xFFFF);
                if (res > 32767) res = 32767;
                vd_u.s16[i] = (int16_t)res;
            }
            rsp->vpr[vd_idx].vec = vd_u.vec;
            break;
        case 0x14: /* VADDC */ {
            uint16_t vco = 0;
            for (int i = 0; i < 8; i++) {
                uint32_t sum = (uint32_t)vs_u.u16[i] + (uint32_t)vt_u.u16[i];
                rsp->acc_lo[i] = (uint16_t)(sum & 0xFFFFu);
                vd_u.u16[i] = (uint16_t)(sum & 0xFFFFu);
                if (sum > 0xFFFFu) vco |= (uint16_t)(1u << i);
            }
            rsp->vco = vco;
            rsp->vpr[vd_idx].vec = vd_u.vec;
            break;
        }
        case 0x15: /* VSUBC */ {
            uint16_t vco = 0;
            for (int i = 0; i < 8; i++) {
                int32_t diff = (int32_t)vs_u.u16[i] - (int32_t)vt_u.u16[i];
                rsp->acc_lo[i] = (uint16_t)(diff & 0xFFFF);
                vd_u.u16[i] = (uint16_t)(diff & 0xFFFF);
                if (diff < 0) vco |= (uint16_t)(1u << i);
                if (diff != 0) vco |= (uint16_t)(1u << (i + 8));
            }
            rsp->vco = vco;
            rsp->vpr[vd_idx].vec = vd_u.vec;
            break;
        }
        case 0x1D: /* VSAW */ {
            uint32_t sel = e & 0xFu;
            if (sel == 8u) {
                for (int i = 0; i < 8; i++) vd_u.s16[i] = rsp->acc_hi[i];
            } else if (sel == 9u) {
                for (int i = 0; i < 8; i++) vd_u.u16[i] = rsp->acc_md[i];
            } else if (sel == 10u) {
                for (int i = 0; i < 8; i++) vd_u.u16[i] = rsp->acc_lo[i];
            } else {
                vd_u.vec = wasm_i16x8_splat(0);
            }
            rsp->vpr[vd_idx].vec = vd_u.vec;
            break;
        }
        case 0x20: /* VLT */
        case 0x21: /* VEQ */
        case 0x22: /* VNE */
        case 0x23: /* VGE */ {
            uint16_t vcc = 0;
            for (int i = 0; i < 8; i++) {
                int16_t s = vs_u.s16[i];
                int16_t t = vt_u.s16[i];
                bool eq_neq = ((rsp->vco >> (i + 8)) & 1u) != 0;
                bool cond = false;
                if (funct == 0x20) cond = (s < t) || ((s == t) && eq_neq && (((rsp->vco >> i) & 1u) != 0));
                else if (funct == 0x21) cond = (s == t) && !eq_neq;
                else if (funct == 0x22) cond = (s != t) || eq_neq;
                else cond = (s > t) || ((s == t) && (!eq_neq || (((rsp->vco >> i) & 1u) == 0)));
                if (cond) vcc |= (uint16_t)(1u << i);
                int16_t res = cond ? s : t;
                rsp->acc_lo[i] = (uint16_t)res;
                vd_u.s16[i] = res;
            }
            rsp->vcc = vcc;
            rsp->vco = 0;
            rsp->vpr[vd_idx].vec = vd_u.vec;
            break;
        }
        case 0x24: /* VCL */ {
            uint16_t vcc = 0;
            uint16_t vco = rsp->vco;
            uint8_t vce = rsp->vce;
            for (int i = 0; i < 8; i++) {
                uint16_t s = vs_u.u16[i];
                uint16_t t = vt_u.u16[i];
                bool sign = ((vco >> i) & 1u) != 0;
                bool ne = ((vco >> (i + 8)) & 1u) != 0;
                bool le = ((rsp->vcc >> i) & 1u) != 0;
                bool ge = ((rsp->vcc >> (i + 8)) & 1u) != 0;
                bool ce = ((vce >> i) & 1u) != 0;
                if (sign) {
                    if (!ne) {
                        uint16_t neg_t = (uint16_t)(-(int16_t)t);
                        bool carry = (s + t) > 0xFFFFu;
                        le = ce ? (s <= neg_t || carry) : (s == 0 && t == 0) ? true : (s <= neg_t);
                        if (ce && (s == 0xFFFFu && t == 0)) le = true;
                    }
                    uint16_t res = le ? (uint16_t)(-(int16_t)t) : s;
                    vd_u.u16[i] = res;
                    rsp->acc_lo[i] = res;
                } else {
                    if (!ne) ge = (s >= t);
                    uint16_t res = ge ? t : s;
                    vd_u.u16[i] = res;
                    rsp->acc_lo[i] = res;
                }
                if (le) vcc |= (uint16_t)(1u << i);
                if (ge) vcc |= (uint16_t)(1u << (i + 8));
            }
            rsp->vcc = vcc;
            rsp->vco = 0;
            rsp->vce = 0;
            rsp->vpr[vd_idx].vec = vd_u.vec;
            break;
        }
        case 0x25: /* VCH */ {
            uint16_t vcc = 0;
            uint16_t vco = 0;
            uint8_t vce = 0;
            for (int i = 0; i < 8; i++) {
                int16_t s = vs_u.s16[i];
                int16_t t = vt_u.s16[i];
                bool sign = ((s ^ t) < 0);
                if (sign) {
                    int16_t neg_t = (int16_t)(-t);
                    int32_t diff = (int32_t)s + (int32_t)t;
                    bool le = (diff <= 0);
                    bool ce = (diff == -1);
                    bool ge = (t < 0);
                    if (le) vcc |= (uint16_t)(1u << i);
                    if (ge) vcc |= (uint16_t)(1u << (i + 8));
                    vco |= (uint16_t)(1u << i);
                    if (diff != 0 && s != (int16_t)~t) vco |= (uint16_t)(1u << (i + 8));
                    if (ce) vce |= (uint8_t)(1u << i);
                    int16_t res = le ? neg_t : s;
                    vd_u.s16[i] = res;
                    rsp->acc_lo[i] = (uint16_t)res;
                } else {
                    int32_t diff = (int32_t)s - (int32_t)t;
                    bool ge = (diff >= 0);
                    bool le = (t < 0);
                    if (le) vcc |= (uint16_t)(1u << i);
                    if (ge) vcc |= (uint16_t)(1u << (i + 8));
                    if (diff != 0) vco |= (uint16_t)(1u << (i + 8));
                    int16_t res = ge ? t : s;
                    vd_u.s16[i] = res;
                    rsp->acc_lo[i] = (uint16_t)res;
                }
            }
            rsp->vcc = vcc;
            rsp->vco = vco;
            rsp->vce = vce;
            rsp->vpr[vd_idx].vec = vd_u.vec;
            break;
        }
        case 0x27: /* VMRG */
            for (int i = 0; i < 8; i++) {
                int16_t res = ((rsp->vcc >> i) & 1u) ? vs_u.s16[i] : vt_u.s16[i];
                rsp->acc_lo[i] = (uint16_t)res;
                vd_u.s16[i] = res;
            }
            rsp->vco = 0;
            rsp->vpr[vd_idx].vec = vd_u.vec;
            break;
        case 0x28: /* VAND */
            rsp->vpr[vd_idx].vec = wasm_v128_and(vs, vt);
            for (int i = 0; i < 8; i++) rsp->acc_lo[i] = rsp->vpr[vd_idx].u16[i];
            break;
        case 0x2A: /* VOR */
            rsp->vpr[vd_idx].vec = wasm_v128_or(vs, vt);
            for (int i = 0; i < 8; i++) rsp->acc_lo[i] = rsp->vpr[vd_idx].u16[i];
            break;
        case 0x2C: /* VXOR */
            rsp->vpr[vd_idx].vec = wasm_v128_xor(vs, vt);
            for (int i = 0; i < 8; i++) rsp->acc_lo[i] = rsp->vpr[vd_idx].u16[i];
            break;
        case 0x2D: /* VNXOR */
            rsp->vpr[vd_idx].vec = wasm_v128_not(wasm_v128_xor(vs, vt));
            for (int i = 0; i < 8; i++) rsp->acc_lo[i] = rsp->vpr[vd_idx].u16[i];
            break;
        case 0x30: /* VRCP */ {
            int32_t in = (int32_t)rsp->vpr[vt_idx].s16[e & 7u];
            rsp_do_rcp(rsp, in, false, vd_idx, vs_idx & 7u);
            break;
        }
        case 0x31: /* VRCPL */ {
            uint16_t lo16 = rsp->vpr[vt_idx].u16[e & 7u];
            int32_t in = rsp->div_dp ? ((rsp->div_in & ~0xFFFF) | (int32_t)lo16) : (int32_t)(int16_t)lo16;
            rsp_do_rcp(rsp, in, false, vd_idx, vs_idx & 7u);
            break;
        }
        case 0x32: /* VRCPH */
        case 0x36: /* VRSQH */
            rsp->div_in = ((int32_t)rsp->vpr[vt_idx].s16[e & 7u]) << 16;
            rsp->div_dp = true;
            rsp->vpr[vd_idx].s16[vs_idx & 7u] = (int16_t)(rsp->div_out >> 16);
            break;
        case 0x34: /* VRSQ */ {
            int32_t in = (int32_t)rsp->vpr[vt_idx].s16[e & 7u];
            rsp_do_rcp(rsp, in, true, vd_idx, vs_idx & 7u);
            break;
        }
        case 0x35: /* VRSQL */ {
            uint16_t lo16 = rsp->vpr[vt_idx].u16[e & 7u];
            int32_t in = rsp->div_dp ? ((rsp->div_in & ~0xFFFF) | (int32_t)lo16) : (int32_t)(int16_t)lo16;
            rsp_do_rcp(rsp, in, true, vd_idx, vs_idx & 7u);
            break;
        }
        default:
            break;
    }
}

static inline int32_t sign_ext7(uint32_t v) {
    return (int32_t)((int8_t)(v << 1)) >> 1;
}

void rsp_lwc2(rsp_state_t *rsp, uint32_t instr) {
    rsp->vmem_ops++;
    uint32_t base = (instr >> 21) & 0x1Fu;
    uint32_t vt = (instr >> 16) & 0x1Fu;
    uint32_t sub = (instr >> 11) & 0x1Fu;
    uint32_t elem = (instr >> 7) & 0xFu;
    int32_t off = sign_ext7(instr & 0x7Fu);

    uint32_t addr = rsp->gpr[base];
    switch (sub) {
        case 0x00: /* LBV */
            addr += (uint32_t)(off * 1);
            rsp->vpr[vt].u8[elem ^ 1u] = rsp_dmem_r8(rsp, addr);
            break;
        case 0x01: /* LSV */
            addr += (uint32_t)(off * 2);
            for (uint32_t i = 0; i < 2; i++) {
                uint32_t lane_b = (elem + i) & 15u;
                rsp->vpr[vt].u8[lane_b ^ 1u] = rsp_dmem_r8(rsp, addr + i);
            }
            break;
        case 0x02: /* LLV */
            addr += (uint32_t)(off * 4);
            for (uint32_t i = 0; i < 4; i++) {
                uint32_t lane_b = (elem + i) & 15u;
                rsp->vpr[vt].u8[lane_b ^ 1u] = rsp_dmem_r8(rsp, addr + i);
            }
            break;
        case 0x03: /* LDV */
            addr += (uint32_t)(off * 8);
            for (uint32_t i = 0; i < 8; i++) {
                uint32_t lane_b = (elem + i) & 15u;
                rsp->vpr[vt].u8[lane_b ^ 1u] = rsp_dmem_r8(rsp, addr + i);
            }
            break;
        case 0x04: /* LQV */ {
            addr += (uint32_t)(off * 16);
            uint32_t end = (addr & ~15u) + 16u;
            for (uint32_t i = 0; addr + i < end && elem + i < 16u; i++) {
                rsp->vpr[vt].u8[(elem + i) ^ 1u] = rsp_dmem_r8(rsp, addr + i);
            }
            break;
        }
        case 0x06: /* LPV */
            addr += (uint32_t)(off * 8);
            for (int i = 0; i < 8; i++) {
                rsp->vpr[vt].s16[i] = (int16_t)((uint16_t)rsp_dmem_r8(rsp, addr + (uint32_t)i) << 8);
            }
            break;
        case 0x07: /* LUV */
            addr += (uint32_t)(off * 8);
            for (int i = 0; i < 8; i++) {
                rsp->vpr[vt].s16[i] = (int16_t)((uint16_t)rsp_dmem_r8(rsp, addr + (uint32_t)i) << 7);
            }
            break;
        case 0x0B: /* LTV (8x8 transpose load into vt..vt+7) */ {
            addr += (uint32_t)(off * 16);
            uint32_t row_base = vt & ~7u;
            uint32_t rstart = (elem >> 1) & 7u;
            uint32_t aligned = addr & ~7u;
            uint32_t byte_off = addr & 7u;
            for (uint32_t i = 0; i < 8; i++) {
                uint32_t vreg = row_base + i;
                uint16_t val = ((uint16_t)rsp_dmem_r8(rsp, aligned + ((byte_off + i * 2u) & 15u)) << 8) |
                               (uint16_t)rsp_dmem_r8(rsp, aligned + ((byte_off + i * 2u + 1u) & 15u));
                rsp->vpr[vreg].u16[rstart] = val;
            }
            break;
        }
        default:
            break;
    }
}

void rsp_swc2(rsp_state_t *rsp, uint32_t instr) {
    rsp->vmem_ops++;
    uint32_t base = (instr >> 21) & 0x1Fu;
    uint32_t vt = (instr >> 16) & 0x1Fu;
    uint32_t sub = (instr >> 11) & 0x1Fu;
    uint32_t elem = (instr >> 7) & 0xFu;
    int32_t off = sign_ext7(instr & 0x7Fu);

    uint32_t addr = rsp->gpr[base];
    switch (sub) {
        case 0x00: /* SBV */
            addr += (uint32_t)(off * 1);
            rsp_dmem_w8(rsp, addr, rsp->vpr[vt].u8[elem ^ 1u]);
            break;
        case 0x01: /* SSV */
            addr += (uint32_t)(off * 2);
            for (uint32_t i = 0; i < 2; i++) {
                rsp_dmem_w8(rsp, addr + i, rsp->vpr[vt].u8[((elem + i) & 15u) ^ 1u]);
            }
            break;
        case 0x02: /* SLV */
            addr += (uint32_t)(off * 4);
            for (uint32_t i = 0; i < 4; i++) {
                rsp_dmem_w8(rsp, addr + i, rsp->vpr[vt].u8[((elem + i) & 15u) ^ 1u]);
            }
            break;
        case 0x03: /* SDV */
            addr += (uint32_t)(off * 8);
            for (uint32_t i = 0; i < 8; i++) {
                rsp_dmem_w8(rsp, addr + i, rsp->vpr[vt].u8[((elem + i) & 15u) ^ 1u]);
            }
            break;
        case 0x04: /* SQV */ {
            addr += (uint32_t)(off * 16);
            uint32_t end = (addr & ~15u) + 16u;
            for (uint32_t i = 0; addr + i < end; i++) {
                rsp_dmem_w8(rsp, addr + i, rsp->vpr[vt].u8[((elem + i) & 15u) ^ 1u]);
            }
            break;
        }
        case 0x0B: /* STV (8x8 transpose store from vt..vt+7) */ {
            addr += (uint32_t)(off * 16);
            uint32_t row_base = vt & ~7u;
            uint32_t rstart = (elem >> 1) & 7u;
            uint32_t aligned = addr & ~7u;
            uint32_t byte_off = addr & 7u;
            for (uint32_t i = 0; i < 8; i++) {
                uint32_t vreg = row_base + i;
                uint16_t val = rsp->vpr[vreg].u16[rstart];
                rsp_dmem_w8(rsp, aligned + ((byte_off + i * 2u) & 15u), (uint8_t)(val >> 8));
                rsp_dmem_w8(rsp, aligned + ((byte_off + i * 2u + 1u) & 15u), (uint8_t)(val & 0xFFu));
            }
            break;
        }
        default:
            break;
    }
}

uint32_t rsp_cfc2(const rsp_state_t *rsp, uint32_t rd) {
    switch (rd & 3u) {
        case 0: return (uint32_t)(int32_t)(int16_t)rsp->vco;
        case 1: return (uint32_t)(int32_t)(int16_t)rsp->vcc;
        case 2: return (uint32_t)rsp->vce;
        default: return 0;
    }
}

void rsp_ctc2(rsp_state_t *rsp, uint32_t rd, uint32_t val) {
    switch (rd & 3u) {
        case 0: rsp->vco = (uint16_t)val; break;
        case 1: rsp->vcc = (uint16_t)val; break;
        case 2: rsp->vce = (uint8_t)val; break;
        default: break;
    }
}

uint32_t rsp_mfc2(const rsp_state_t *rsp, uint32_t rd, uint32_t e) {
    uint8_t hi = rsp->vpr[rd].u8[(e & 15u) ^ 1u];
    uint8_t lo = rsp->vpr[rd].u8[((e + 1u) & 15u) ^ 1u];
    return (uint32_t)(int32_t)(int16_t)(((uint16_t)hi << 8) | lo);
}

void rsp_mtc2(rsp_state_t *rsp, uint32_t rd, uint32_t e, uint32_t val) {
    rsp->vpr[rd].u8[(e & 15u) ^ 1u] = (uint8_t)((val >> 8) & 0xFFu);
    rsp->vpr[rd].u8[((e + 1u) & 15u) ^ 1u] = (uint8_t)(val & 0xFFu);
}
