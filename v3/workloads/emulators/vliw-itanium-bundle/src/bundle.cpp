#include "bundle.hpp"

namespace epic {

namespace {

inline Slot nop() { return {0, OP_NOP, 0, 0, 0, 0}; }
inline Slot brk() { return {0, OP_BREAK, 0, 0, 0, 0}; }

inline Slot add(uint8_t qp, uint8_t r1, uint8_t r2, uint8_t r3) {
    return {qp, OP_ADD, r1, r2, r3, 0};
}
inline Slot sub(uint8_t qp, uint8_t r1, uint8_t r2, uint8_t r3) {
    return {qp, OP_SUB, r1, r2, r3, 0};
}
inline Slot adds(uint8_t qp, uint8_t r1, int8_t imm, uint8_t r3) {
    return {qp, OP_ADDS, r1, uint8_t(imm & 0x7F), r3, 0};
}
inline Slot shladd(uint8_t qp, uint8_t r1, uint8_t r2, uint8_t cnt, uint8_t r3) {
    return {qp, OP_SHLADD, r1, r2, r3, cnt};
}
inline Slot ld8(uint8_t qp, uint8_t r1, uint8_t base, int8_t imm = 0) {
    return {qp, OP_LD8, r1, uint8_t(imm & 0x7F), base, 0};
}
inline Slot ld8_s(uint8_t qp, uint8_t r1, uint8_t base, int8_t imm = 0) {
    return {qp, OP_LD8_S, r1, uint8_t(imm & 0x7F), base, 0};
}
inline Slot ld8_a(uint8_t qp, uint8_t r1, uint8_t base, int8_t imm = 0) {
    return {qp, OP_LD8_A, r1, uint8_t(imm & 0x7F), base, 0};
}
inline Slot st8(uint8_t qp, uint8_t src, uint8_t base, int8_t imm = 0) {
    return {qp, OP_ST8, src, uint8_t(imm & 0x7F), base, 0};
}
inline Slot chk_s(uint8_t qp, uint8_t reg, uint16_t target) {
    return {qp, OP_CHK_S, reg, uint8_t((target >> 7) & 0x7F), uint8_t(target & 0x7F), 0};
}
inline Slot chk_a_clr(uint8_t qp, uint8_t reg, uint16_t target) {
    return {qp, OP_CHK_A_CLR, reg, uint8_t((target >> 7) & 0x7F), uint8_t(target & 0x7F), 0};
}
inline Slot cmp_lt(uint8_t qp, uint8_t p1, uint8_t p2, uint8_t r2, uint8_t r3, bool unc = false) {
    return {qp, unc ? OP_CMP_LT_UNC : OP_CMP_LT, p1, p2, r2, r3};
}
inline Slot cmp_eq(uint8_t qp, uint8_t p1, uint8_t p2, uint8_t r2, uint8_t r3, bool unc = false) {
    return {qp, unc ? OP_CMP_EQ_UNC : OP_CMP_EQ, p1, p2, r2, r3};
}
inline Slot mov_ar_lc(uint8_t qp, uint8_t r2, int8_t imm = 0) {
    return {qp, OP_MOV_AR_LC, 0, r2, uint8_t(imm & 0x7F), 0};
}
inline Slot br_cond(uint8_t qp, uint16_t target) {
    return {qp, OP_BR_COND, 0, uint8_t((target >> 7) & 0x7F), uint8_t(target & 0x7F), 0};
}
inline Slot br_cloop(uint16_t target) {
    return {0, OP_BR_CLOOP, 0, uint8_t((target >> 7) & 0x7F), uint8_t(target & 0x7F), 0};
}
inline Slot br_call(uint8_t qp, uint8_t br_idx, uint16_t target) {
    return {qp, OP_BR_CALL, br_idx, uint8_t((target >> 7) & 0x7F), uint8_t(target & 0x7F), 0};
}
inline Slot br_ret(uint8_t qp, uint8_t br_idx) {
    return {qp, OP_BR_RET, br_idx, 0, 0, 0};
}

inline void write_u64(uint8_t* mem, uint32_t addr, uint64_t val) {
    for (int i = 0; i < 8; i++) mem[addr + i] = uint8_t((val >> (i * 8)) & 0xFFu);
}

} // namespace

uint32_t build_guest_workload(Bundle* code, uint8_t* mem) {
    // Seed guest memory:
    // 0x2000..0x2200: 64 x int64_t array A for predicated if-converted selection/min-max & reduction
    // 0x3000..0x3200: 64 x int64_t array B (pointers/values for ALAT & speculative load)
    // 0x4000..0x4200: 64 x int64_t scratch / aliasing target
    uint64_t rng = 0x1A64E91C0128ULL;
    for (uint32_t i = 0; i < 64; i++) {
        rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
        int64_t v = int64_t((rng >> 32) & 0xFFFFu) - 32768;
        write_u64(mem, 0x2000u + i * 8u, uint64_t(v));

        // Every 4th entry in B points to guarded address (0x10040) to trigger NaT=1 & chk.s recovery!
        // Others point to valid 0x4000 + (i&7)*8
        uint64_t ptr = (i % 4 == 3) ? (GUARD_ADDR + 0x40u) : (0x4000u + (i & 7u) * 8u);
        write_u64(mem, 0x3000u + i * 8u, ptr);
        write_u64(mem, 0x4000u + i * 8u, 1000ULL + i * 17ULL);
    }

    uint32_t pc = 0;

    // -------------------------------------------------------------------------
    // Phase 1: Predicated If-Converted Loop (Array min/max/abs-sum via br.cloop)
    // r10 = base (0x2000), r11 = acc_pos, r12 = acc_neg, r13 = min_val, r14 = max_val
    // -------------------------------------------------------------------------
    code[pc++] = pack_mlx_bundle(adds(0, 10, 0, 0), 0, 10, 0x2000ULL);
    code[pc++] = pack_bundle(TMPL_MII_STOP,
        adds(0, 11, 0, 0),
        adds(0, 12, 0, 0),
        adds(0, 15, 63, 0)); // r15 = 63 (ar.lc = 63 -> 64 iterations)
    code[pc++] = pack_bundle(TMPL_MII_STOP,
        adds(0, 13, 0, 0),
        adds(0, 14, 0, 0),
        mov_ar_lc(0, 15, 0));
    code[pc++] = pack_mlx_bundle(nop(), 0, 13, 0x7FFF0000ULL); // min_val = large
    code[pc++] = pack_mlx_bundle(nop(), 0, 14, uint64_t(-0x7FFF0000LL)); // max_val = small

    const uint32_t loop1_pc = pc; // bundle 5
    code[pc++] = pack_bundle(TMPL_M_MI,
        ld8(0, 20, 10, 0),          // r20 = mem[r10] ;;
        adds(0, 10, 8, 10),         // r10 += 8
        adds(0, 21, 0, 0));         // r21 = 0
    code[pc++] = pack_bundle(TMPL_MII_STOP,
        cmp_lt(0, 1, 2, 20, 21, true), // p1 = (r20 < 0), p2 = (r20 >= 0) ;;
        cmp_lt(0, 3, 4, 20, 13, true), // p3 = (r20 < min_val)
        cmp_lt(0, 5, 6, 14, 20, true)); // p5 = (max_val < r20)
    code[pc++] = pack_bundle(TMPL_MIB,
        add(2, 11, 11, 20),         // (p2) acc_pos += r20
        sub(1, 12, 12, 20),         // (p1) acc_neg -= r20 (abs sum of negatives)
        nop());
    code[pc++] = pack_bundle(TMPL_MIB,
        adds(3, 13, 0, 20),         // (p3) min_val = r20
        adds(5, 14, 0, 20),         // (p5) max_val = r20
        br_cloop(uint16_t(loop1_pc)));

    // -------------------------------------------------------------------------
    // Phase 2: Control Speculation with ld8.s + NaT propagation + chk.s recovery
    // Iterate 32 pointers from 0x3000:
    //   ld8.s r30 = [ptr] ;; (sets NaT[30]=1 when ptr is guarded 0x10040!)
    //   shladd r31 = r30, 1, r30  (NaT propagates r30 -> r31!)
    //   adds r32 = r31 + 7        (NaT propagates r31 -> r32!)
    //   chk.s r32, recov_pc
    // -------------------------------------------------------------------------
    code[pc++] = pack_mlx_bundle(adds(0, 25, 0, 0), 0, 24, 0x3000ULL); // r24 = 0x3000
    code[pc++] = pack_bundle(TMPL_MII_STOP,
        adds(0, 26, 31, 0),         // ar_lc = 31 (32 iters)
        adds(0, 27, 0, 0),          // r27 = total speculative sum
        mov_ar_lc(0, 26, 0));

    const uint32_t loop2_pc = pc;
    code[pc++] = pack_bundle(TMPL_M_MI,
        ld8(0, 28, 24, 0),          // r28 = ptr ;;
        adds(0, 24, 8, 24),         // r24 += 8
        nop());
    code[pc++] = pack_bundle(TMPL_M_MI,
        ld8_s(0, 30, 28, 0),        // speculative load! ;;
        nop(),
        nop());
    code[pc++] = pack_bundle(TMPL_MII_STOP,
        shladd(0, 31, 30, 1, 30),   // r31 = r30 * 3 (propagates NaT!)
        adds(0, 32, 7, 31),         // r32 = r31 + 7 (propagates NaT!)
        nop());
    const uint32_t chk_s_pc = pc;
    code[pc++] = pack_bundle(TMPL_MIB,
        chk_s(0, 32, 0),            // patched below to recovery stub!
        add(0, 27, 27, 32),         // r27 += r32
        br_cloop(uint16_t(loop2_pc)));

    // -------------------------------------------------------------------------
    // Phase 3: Data Speculation with ld8.a + aliasing st8 + ALAT chk.a.clr
    // Run 24 iterations:
    //   ld8.a r40 = [0x4000]  (loads into ALAT)
    //   On even iterations, store to 0x4080 (no alias -> ALAT hit!)
    //   On odd iterations, store to 0x4000 (aliases -> SIMD ALAT invalidation!)
    //   chk.a.clr r40, alat_recov_pc
    // -------------------------------------------------------------------------
    code[pc++] = pack_mlx_bundle(adds(0, 41, 0, 0), 0, 38, 0x4000ULL);
    code[pc++] = pack_mlx_bundle(adds(0, 42, 0, 0), 0, 39, 0x4080ULL);
    code[pc++] = pack_bundle(TMPL_MII_STOP,
        adds(0, 43, 23, 0),         // 24 iters
        adds(0, 44, 0, 0),          // r44 = ALAT sum
        mov_ar_lc(0, 43, 0));
    code[pc++] = pack_bundle(TMPL_MII_STOP,
        adds(0, 45, 0, 0),          // r45 = iter counter
        adds(0, 46, 1, 0),          // r46 = const 1
        nop());

    const uint32_t loop3_pc = pc;
    code[pc++] = pack_bundle(TMPL_MII_STOP,
        ld8_a(0, 40, 38, 0),        // advanced load r40 from [0x4000] ;;
        {0, OP_AND, 47, 45, 46, 0}, // r47 = r45 & 1
        adds(0, 45, 1, 45));        // r45++
    code[pc++] = pack_bundle(TMPL_MII_STOP,
        cmp_eq(0, 7, 8, 47, 46, true), // p7 = odd (alias!), p8 = even (no alias)
        adds(0, 48, 5, 45),         // value to store = r45 + 5
        nop());
    code[pc++] = pack_bundle(TMPL_MMI,
        st8(7, 48, 38, 0),          // (p7) aliasing store to 0x4000!
        st8(8, 48, 39, 0),          // (p8) non-aliasing store to 0x4080
        nop());
    const uint32_t chk_a_pc = pc;
    code[pc++] = pack_bundle(TMPL_MIB,
        chk_a_clr(0, 40, 0),        // patched below to ALAT recovery!
        add(0, 44, 44, 40),         // r44 += r40
        br_cloop(uint16_t(loop3_pc)));

    // -------------------------------------------------------------------------
    // Phase 4: Subroutine Call & Return (br.call / br.ret)
    // -------------------------------------------------------------------------
    const uint32_t call_ret_pc = pc + 1;
    code[pc++] = pack_bundle(TMPL_BBB,
        br_call(0, 0, uint16_t(pc + 2)),
        nop(),
        nop());
    code[pc++] = pack_bundle(TMPL_MII_STOP,
        add(0, 50, 11, 12),
        add(0, 51, 27, 44),
        brk());

    // Helper subroutine called via br.call b0
    code[pc++] = pack_bundle(TMPL_MII_STOP,
        add(0, 52, 13, 14),
        shladd(0, 53, 52, 2, 11),
        nop());
    code[pc++] = pack_bundle(TMPL_BBB,
        br_ret(0, 0),
        nop(),
        nop());
    (void)call_ret_pc;

    // -------------------------------------------------------------------------
    // Recovery Stub 1: NaT recovery for chk.s r32
    // Replaces guarded r32 with safe fallback value 42, clears NaT, jumps back to chk_s_pc+1?
    // Wait: chk_s jumps directly to recovery; in our ISA chk_s_pc bundle also had add+br_cloop,
    // so let's make chk_s resume at chk_s_pc (skipping chk_s via predicate? No, patch chk_s_pc to put chk.s alone or add+br_cloop in recovery!).
    // -------------------------------------------------------------------------
    const uint32_t nat_recov_pc = pc;
    code[pc++] = pack_bundle(TMPL_MII_STOP,
        adds(0, 32, 42, 0),         // r32 = 42 (clears NaT[32]!)
        add(0, 27, 27, 32),         // finish the bundle's r27 += r32
        nop());
    code[pc++] = pack_bundle(TMPL_BBB,
        br_cloop(uint16_t(loop2_pc)),
        br_cond(0, uint16_t(chk_s_pc + 1)),
        nop());

    // Recovery Stub 2: ALAT recovery for chk.a.clr r40
    const uint32_t alat_recov_pc = pc;
    code[pc++] = pack_bundle(TMPL_M_MI,
        ld8(0, 40, 38, 0),          // reload fresh value from [0x4000] ;;
        nop(),
        nop());
    code[pc++] = pack_bundle(TMPL_MII_STOP,
        add(0, 44, 44, 40),
        nop(),
        nop());
    code[pc++] = pack_bundle(TMPL_BBB,
        br_cloop(uint16_t(loop3_pc)),
        br_cond(0, uint16_t(chk_a_pc + 1)),
        nop());

    // Patch recovery branch targets into chk_s_pc and chk_a_pc
    code[chk_s_pc] = pack_bundle(TMPL_MIB,
        chk_s(0, 32, uint16_t(nat_recov_pc)),
        add(0, 27, 27, 32),
        br_cloop(uint16_t(loop2_pc)));

    code[chk_a_pc] = pack_bundle(TMPL_MIB,
        chk_a_clr(0, 40, uint16_t(alat_recov_pc)),
        add(0, 44, 44, 40),
        br_cloop(uint16_t(loop3_pc)));

    return pc;
}

} // namespace epic
