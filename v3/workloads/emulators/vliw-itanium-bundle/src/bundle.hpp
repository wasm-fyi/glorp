#pragma once

#include "epic.hpp"

namespace epic {

inline uint64_t pack_slot(const Slot& s) {
    uint64_t v = 0;
    v |= uint64_t(s.qp & 0x3Fu);
    v |= uint64_t(uint8_t(s.op) & 0x7Fu) << 6;
    v |= uint64_t(s.a & 0x7Fu) << 13;
    v |= uint64_t(s.b & 0x7Fu) << 20;
    v |= uint64_t(s.c & 0x7Fu) << 27;
    v |= uint64_t(s.d & 0x7Fu) << 34;
    return v;
}

inline Slot unpack_slot(uint64_t raw) {
    Slot s;
    s.qp = uint8_t(raw & 0x3Fu);
    s.op = EpicOp((raw >> 6) & 0x7Fu);
    s.a  = uint8_t((raw >> 13) & 0x7Fu);
    s.b  = uint8_t((raw >> 20) & 0x7Fu);
    s.c  = uint8_t((raw >> 27) & 0x7Fu);
    s.d  = uint8_t((raw >> 34) & 0x7Fu);
    return s;
}

inline Bundle pack_bundle(Template tmpl, Slot s0, Slot s1, Slot s2) {
    const uint64_t k0 = pack_slot(s0) & ((1ULL << 41) - 1ULL);
    const uint64_t k1 = pack_slot(s1) & ((1ULL << 41) - 1ULL);
    const uint64_t k2 = pack_slot(s2) & ((1ULL << 41) - 1ULL);

    Bundle b;
    // lo[4:0] = tmpl, lo[45:5] = k0, lo[63:46] = k1[17:0]
    b.lo = uint64_t(uint8_t(tmpl) & 0x1Fu)
         | (k0 << 5)
         | ((k1 & 0x3FFFFULL) << 46);
    // hi[22:0] = k1[40:18], hi[63:23] = k2
    b.hi = (k1 >> 18) | (k2 << 23);
    return b;
}

inline Bundle pack_mlx_bundle(Slot s0, uint8_t qp, uint8_t dst_reg, uint64_t imm64) {
    const uint64_t k0 = pack_slot(s0) & ((1ULL << 41) - 1ULL);
    const uint64_t k1 = imm64 & ((1ULL << 41) - 1ULL);
    const uint64_t imm_hi23 = (imm64 >> 41) & 0x7FFFFFULL;
    const uint64_t k2 = imm_hi23
                      | (uint64_t(dst_reg & 0x7Fu) << 23)
                      | (uint64_t(qp & 0x3Fu) << 30)
                      | (uint64_t(uint8_t(OP_MOVL) & 0x1Fu) << 36);
    Bundle b;
    b.lo = uint64_t(uint8_t(TMPL_MLX) & 0x1Fu)
         | (k0 << 5)
         | ((k1 & 0x3FFFFULL) << 46);
    b.hi = (k1 >> 18) | (k2 << 23);
    return b;
}

inline uint8_t bundle_template(const Bundle& b) {
    return uint8_t(b.lo & 0x1Fu);
}

inline uint64_t bundle_raw_slot(const Bundle& b, int idx) {
    constexpr uint64_t MASK41 = (1ULL << 41) - 1ULL;
    if (idx == 0) {
        return (b.lo >> 5) & MASK41;
    } else if (idx == 1) {
        return ((b.lo >> 46) | (b.hi << 18)) & MASK41;
    } else {
        return (b.hi >> 23) & MASK41;
    }
}

uint32_t build_guest_workload(Bundle* code, uint8_t* mem);

} // namespace epic
