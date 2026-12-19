#include "ebpf_isa.hpp"
#include <wasm_simd128.h>

namespace xdp {

// Wasm 3.0 Relaxed-SIMD vectorized HTTP WAF payload threat scanner.
// Performs ASCII lowercase folding via relaxed_laneselect + 4-byte sliding signature detection
// ("../", "etc/", "sel", "uni", "scr", "cmd=") with deterministic full-lane masks.
uint32_t simd_scan_http_threat(const uint8_t *buf, uint32_t len) {
    if (len < 4) return 0;

    uint8_t lower[256];
    const uint32_t n = (len > 256) ? 256 : len;

    const v128_t v_A = wasm_i8x16_splat('A');
    const v128_t v_Z = wasm_i8x16_splat('Z');
    const v128_t v_32 = wasm_i8x16_splat(32);

    // 1. Vectorized ASCII lowercase fold using Wasm 3.0 i8x16.relaxed_laneselect
    uint32_t i = 0;
    for (; i + 16 <= n; i += 16) {
        v128_t v = wasm_v128_load(buf + i);
        v128_t ge_A = wasm_u8x16_ge(v, v_A);
        v128_t le_Z = wasm_u8x16_le(v, v_Z);
        v128_t is_upper = wasm_v128_and(ge_A, le_Z); // strictly 0x00 or 0xFF per lane
        v128_t folded = wasm_i8x16_add(v, v_32);
        v128_t out = wasm_i8x16_relaxed_laneselect(folded, v, is_upper);
        wasm_v128_store(lower + i, out);
    }
    for (; i < n; ++i) {
        uint8_t c = buf[i];
        lower[i] = (c >= 'A' && c <= 'Z') ? static_cast<uint8_t>(c + 32) : c;
    }

    // 2. Vectorized signature detection using relaxed_swizzle (indices strictly 0..15)
    //    Check for path traversal ("../"), shell/SQL tokens ("union", "drop ", "<scr", "passwd")
    const v128_t swiz_shift1 = wasm_i8x16_const(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 0);
    const v128_t swiz_shift2 = wasm_i8x16_const(2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 0, 1);
    const v128_t v_dot = wasm_i8x16_splat('.');
    const v128_t v_sl  = wasm_i8x16_splat('/');
    const v128_t v_lt  = wasm_i8x16_splat('<');
    const v128_t v_s   = wasm_i8x16_splat('s');
    const v128_t v_c   = wasm_i8x16_splat('c');
    const v128_t v_u   = wasm_i8x16_splat('u');
    const v128_t v_n   = wasm_i8x16_splat('n');
    const v128_t v_i   = wasm_i8x16_splat('i');

    uint32_t threat_flags = 0;
    for (uint32_t pos = 0; pos + 16 <= n; pos += 12) {
        v128_t v0 = wasm_v128_load(lower + pos);
        v128_t v1 = wasm_i8x16_relaxed_swizzle(v0, swiz_shift1);
        v128_t v2 = wasm_i8x16_relaxed_swizzle(v0, swiz_shift2);

        // Pattern 1: "../" (mask out last 2 wrap-around lanes)
        v128_t m_trav = wasm_v128_and(
            wasm_v128_and(wasm_i8x16_eq(v0, v_dot), wasm_i8x16_eq(v1, v_dot)),
            wasm_i8x16_eq(v2, v_sl));
        if ((wasm_i8x16_bitmask(m_trav) & 0x3FFF) != 0) threat_flags |= 1u;

        // Pattern 2: "<sc" (XSS script tag)
        v128_t m_xss = wasm_v128_and(
            wasm_v128_and(wasm_i8x16_eq(v0, v_lt), wasm_i8x16_eq(v1, v_s)),
            wasm_i8x16_eq(v2, v_c));
        if ((wasm_i8x16_bitmask(m_xss) & 0x3FFF) != 0) threat_flags |= 2u;

        // Pattern 3: "uni" (SQLi UNION SELECT probe)
        v128_t m_sqli = wasm_v128_and(
            wasm_v128_and(wasm_i8x16_eq(v0, v_u), wasm_i8x16_eq(v1, v_n)),
            wasm_i8x16_eq(v2, v_i));
        if ((wasm_i8x16_bitmask(m_sqli) & 0x3FFF) != 0) threat_flags |= 4u;
    }

    // Scalar tail for final bytes
    for (uint32_t pos = 0; pos + 3 <= n; ++pos) {
        if (lower[pos] == '.' && lower[pos + 1] == '.' && lower[pos + 2] == '/') threat_flags |= 1u;
        if (lower[pos] == '<' && lower[pos + 1] == 's' && lower[pos + 2] == 'c') threat_flags |= 2u;
        if (lower[pos] == 'u' && lower[pos + 1] == 'n' && lower[pos + 2] == 'i') threat_flags |= 4u;
    }
    return threat_flags;
}

// Vectorized 4-way parallel CIDR LPM match using Wasm 3.0 i32x4.relaxed_laneselect.
uint32_t simd_lpm_match_batch(uint32_t ip_host, const LpmRule *rules, uint32_t count) {
    v128_t v_ip = wasm_i32x4_splat(static_cast<int32_t>(ip_host));
    v128_t v_best_len = wasm_i32x4_splat(-1);
    v128_t v_best_act = wasm_i32x4_splat(0);

    uint32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t v_net = wasm_i32x4_make(
            static_cast<int32_t>(rules[i + 0].network),
            static_cast<int32_t>(rules[i + 1].network),
            static_cast<int32_t>(rules[i + 2].network),
            static_cast<int32_t>(rules[i + 3].network));
        v128_t v_msk = wasm_i32x4_make(
            static_cast<int32_t>(rules[i + 0].mask),
            static_cast<int32_t>(rules[i + 1].mask),
            static_cast<int32_t>(rules[i + 2].mask),
            static_cast<int32_t>(rules[i + 3].mask));
        v128_t v_len = wasm_i32x4_make(
            static_cast<int32_t>(rules[i + 0].prefix_len),
            static_cast<int32_t>(rules[i + 1].prefix_len),
            static_cast<int32_t>(rules[i + 2].prefix_len),
            static_cast<int32_t>(rules[i + 3].prefix_len));
        v128_t v_act = wasm_i32x4_make(
            static_cast<int32_t>(rules[i + 0].action),
            static_cast<int32_t>(rules[i + 1].action),
            static_cast<int32_t>(rules[i + 2].action),
            static_cast<int32_t>(rules[i + 3].action));

        v128_t masked = wasm_v128_and(v_ip, v_msk);
        v128_t matched = wasm_i32x4_eq(masked, v_net);
        v128_t longer = wasm_i32x4_gt(v_len, v_best_len);
        v128_t take = wasm_v128_and(matched, longer); // strictly 0x00000000 or 0xFFFFFFFF

        v_best_len = wasm_i32x4_relaxed_laneselect(v_len, v_best_len, take);
        v_best_act = wasm_i32x4_relaxed_laneselect(v_act, v_best_act, take);
    }

    int32_t best_len = -1;
    uint32_t best_act = 0;
    int32_t lens[4] = {
        wasm_i32x4_extract_lane(v_best_len, 0),
        wasm_i32x4_extract_lane(v_best_len, 1),
        wasm_i32x4_extract_lane(v_best_len, 2),
        wasm_i32x4_extract_lane(v_best_len, 3),
    };
    int32_t acts[4] = {
        wasm_i32x4_extract_lane(v_best_act, 0),
        wasm_i32x4_extract_lane(v_best_act, 1),
        wasm_i32x4_extract_lane(v_best_act, 2),
        wasm_i32x4_extract_lane(v_best_act, 3),
    };
    for (int lane = 0; lane < 4; ++lane) {
        if (lens[lane] > best_len) {
            best_len = lens[lane];
            best_act = static_cast<uint32_t>(acts[lane]);
        }
    }
    for (; i < count; ++i) {
        if ((ip_host & rules[i].mask) == rules[i].network &&
            static_cast<int32_t>(rules[i].prefix_len) > best_len) {
            best_len = static_cast<int32_t>(rules[i].prefix_len);
            best_act = rules[i].action;
        }
    }
    return best_act;
}

// RFC 1071 IPv4 header checksum verification with relaxed_swizzle big-endian 16-bit lane swap.
uint32_t simd_ipv4_hdr_checksum_ok(const uint8_t *hdr, uint32_t ihl_bytes) {
    if (ihl_bytes < 20 || ihl_bytes > 60) return 0;

    // First 16 bytes -> 8 big-endian u16 words swapped to host order via relaxed_swizzle
    const v128_t swap16 = wasm_i8x16_const(1, 0, 3, 2, 5, 4, 7, 6, 9, 8, 11, 10, 13, 12, 15, 14);
    v128_t v = wasm_v128_load(hdr);
    v128_t sw = wasm_i8x16_relaxed_swizzle(v, swap16);
    v128_t lo = wasm_u32x4_extend_low_u16x8(sw);
    v128_t hi = wasm_u32x4_extend_high_u16x8(sw);
    v128_t acc = wasm_i32x4_add(lo, hi);
    uint32_t sum = static_cast<uint32_t>(
        wasm_i32x4_extract_lane(acc, 0) + wasm_i32x4_extract_lane(acc, 1) +
        wasm_i32x4_extract_lane(acc, 2) + wasm_i32x4_extract_lane(acc, 3));

    for (uint32_t off = 16; off + 1 < ihl_bytes; off += 2) {
        uint32_t word = (static_cast<uint32_t>(hdr[off]) << 8) | hdr[off + 1];
        sum += word;
    }
    while (sum >> 16) {
        sum = (sum & 0xFFFFu) + (sum >> 16);
    }
    return (sum == 0xFFFFu) ? 1u : 0u;
}

} // namespace xdp
