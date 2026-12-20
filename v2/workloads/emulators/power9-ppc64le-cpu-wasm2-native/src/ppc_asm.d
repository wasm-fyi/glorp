module ppc_asm;

import ppc_state;

@nogc nothrow:

enum ulong ADDR_PROG1 = 0x0000_0000UL;
enum ulong ADDR_PROG2 = 0x0001_0000UL;
enum ulong ADDR_PROG3 = 0x0002_0000UL;

// Data regions
enum ulong P1_PACKED_BASE   = 0x0003_0000UL;
enum ulong P1_BE_BASE       = 0x0003_0200UL;
enum ulong P1_B64_ENC_TBL   = 0x0003_1000UL;
enum ulong P1_B64_DEC_TBL   = 0x0003_1100UL;
enum ulong P1_B64_OUT       = 0x0003_2000UL;
enum ulong P1_B64_RT        = 0x0003_2400UL;
enum ulong P1_SUMMARY       = 0x0003_3000UL;

enum ulong P2_ARRAY_BASE    = 0x0004_0000UL;
enum ulong P2_KEYS_BASE     = 0x0004_1800UL;
enum ulong P2_PROBE_BASE    = 0x0004_2000UL;
enum ulong P2_SUMMARY       = 0x0004_3000UL;

enum ulong P3_SIG_BASE      = 0x0005_0000UL;
enum ulong P3_WGT_BASE      = 0x0005_1000UL;
enum ulong P3_TAPS_SPLAT    = 0x0005_2000UL;
enum ulong P3_VPERM_MASKS   = 0x0005_2100UL;
enum ulong P3_FIR_OUT       = 0x0005_3000UL;
enum ulong P3_JMPTBL        = 0x0005_4000UL;
enum ulong P3_SUMMARY       = 0x0005_4100UL;

struct Fixup {
    ulong atAddr;
    uint  labelId;
    bool  isCond;
    uint  bo;
    uint  bi;
    bool  lk;
}

struct PpcAsm {
@nogc nothrow:
    PpcState* st;
    ulong cursor;
    ulong[64] labels;
    uint labelCount;
    Fixup[128] fixups;
    uint fixupCount;

    void begin(PpcState* state, ulong startAddr) {
        st = state;
        cursor = startAddr;
        labelCount = 0;
        fixupCount = 0;
    }

    uint newLabel() {
        uint id = labelCount++;
        labels[id] = ulong.max;
        return id;
    }

    void bind(uint id) {
        labels[id] = cursor;
    }

    void emit(uint insn) {
        st.writeU32(cursor, insn);
        cursor += 4UL;
    }

    void patchFixups() {
        for (uint i = 0; i < fixupCount; i++) {
            Fixup f = fixups[i];
            long disp = cast(long)(labels[f.labelId] - f.atAddr);
            uint insn;
            if (!f.isCond) {
                insn = (18u << 26) | (cast(uint) disp & 0x03FF_FFFCu) | (f.lk ? 1u : 0u);
            } else {
                insn = (16u << 26) | ((f.bo & 31u) << 21) | ((f.bi & 31u) << 16) |
                       (cast(uint) disp & 0xFFFCu) | (f.lk ? 1u : 0u);
            }
            st.writeU32(f.atAddr, insn);
        }
    }

    // ---- Branch emitters ----
    void b(uint labelId) {
        fixups[fixupCount++] = Fixup(cursor, labelId, false, 0, 0, false);
        emit(0);
    }

    void bl(uint labelId) {
        fixups[fixupCount++] = Fixup(cursor, labelId, false, 0, 0, true);
        emit(0);
    }

    void bc(uint bo, uint bi, uint labelId) {
        fixups[fixupCount++] = Fixup(cursor, labelId, true, bo, bi, false);
        emit(0);
    }

    void beq(uint crf, uint id) { bc(12u, crf * 4u + 2u, id); }
    void bne(uint crf, uint id) { bc(4u,  crf * 4u + 2u, id); }
    void blt(uint crf, uint id) { bc(12u, crf * 4u + 0u, id); }
    void bge(uint crf, uint id) { bc(4u,  crf * 4u + 0u, id); }
    void bgt(uint crf, uint id) { bc(12u, crf * 4u + 1u, id); }
    void ble(uint crf, uint id) { bc(4u,  crf * 4u + 1u, id); }
    void bso(uint crf, uint id) { bc(12u, crf * 4u + 3u, id); }

    void bdnz(uint id)            { bc(16u, 0u, id); }
    void bdz(uint id)             { bc(18u, 0u, id); }
    void bdnzt(uint bi, uint id)  { bc(8u,  bi, id); }
    void bdnzf(uint bi, uint id)  { bc(0u,  bi, id); }

    void bclr(uint bo, uint bi, bool lk = false) {
        emit((19u << 26) | ((bo & 31u) << 21) | ((bi & 31u) << 16) | (16u << 1) | (lk ? 1u : 0u));
    }
    void blr() { bclr(20u, 0u, false); }

    void bcctr(uint bo, uint bi, bool lk = false) {
        emit((19u << 26) | ((bo & 31u) << 21) | ((bi & 31u) << 16) | (528u << 1) | (lk ? 1u : 0u));
    }
    void bctr() { bcctr(20u, 0u, false); }

    // ---- Encoding helpers ----
    static uint encD(uint opcd, uint rt, uint ra, int imm) {
        return (opcd << 26) | ((rt & 31u) << 21) | ((ra & 31u) << 16) | (cast(uint) imm & 0xFFFFu);
    }

    static uint encDS(uint opcd, uint rt, uint ra, int ds, uint xo2) {
        return (opcd << 26) | ((rt & 31u) << 21) | ((ra & 31u) << 16) | (cast(uint) ds & 0xFFFCu) | (xo2 & 3u);
    }

    static uint encX(uint opcd, uint rt, uint ra, uint rb, uint xo10, bool rc = false) {
        return (opcd << 26) | ((rt & 31u) << 21) | ((ra & 31u) << 16) | ((rb & 31u) << 11) |
               ((xo10 & 0x3FFu) << 1) | (rc ? 1u : 0u);
    }

    static uint encXO(uint rt, uint ra, uint rb, bool oe, uint xo9, bool rc = false) {
        return (31u << 26) | ((rt & 31u) << 21) | ((ra & 31u) << 16) | ((rb & 31u) << 11) |
               ((oe ? 1u : 0u) << 10) | ((xo9 & 0x1FFu) << 1) | (rc ? 1u : 0u);
    }

    static uint encM(uint opcd, uint rs, uint ra, uint sh, uint mb, uint me, bool rc = false) {
        return (opcd << 26) | ((rs & 31u) << 21) | ((ra & 31u) << 16) | ((sh & 31u) << 11) |
               ((mb & 31u) << 6) | ((me & 31u) << 1) | (rc ? 1u : 0u);
    }

    static uint encMD(uint rs, uint ra, uint sh, uint mb, uint xo3, bool rc = false) {
        return (30u << 26) | ((rs & 31u) << 21) | ((ra & 31u) << 16) | ((sh & 31u) << 11) |
               ((mb & 31u) << 6) | (((mb >> 5) & 1u) << 5) | ((xo3 & 7u) << 2) |
               (((sh >> 5) & 1u) << 1) | (rc ? 1u : 0u);
    }

    static uint encXX1(uint xt, uint ra, uint rb, uint xo10) {
        return (31u << 26) | ((xt & 31u) << 21) | ((ra & 31u) << 16) | ((rb & 31u) << 11) |
               ((xo10 & 0x3FFu) << 1) | ((xt >> 5) & 1u);
    }

    static uint encXX3(uint xt, uint xa, uint xb, uint xo8) {
        return (60u << 26) | ((xt & 31u) << 21) | ((xa & 31u) << 16) | ((xb & 31u) << 11) |
               ((xo8 & 0xFFu) << 3) | (((xb >> 5) & 1u) << 1) | (((xa >> 5) & 1u) << 2) | ((xt >> 5) & 1u);
    }

    static uint encXX3Perm(uint xt, uint xa, uint xb, uint dm) {
        return (60u << 26) | ((xt & 31u) << 21) | ((xa & 31u) << 16) | ((xb & 31u) << 11) |
               ((dm & 3u) << 8) | (0x0Au << 3) | (((xb >> 5) & 1u) << 1) | (((xa >> 5) & 1u) << 2) | ((xt >> 5) & 1u);
    }

    static uint encVX(uint vrt, uint vra, uint vrb, uint xo11) {
        return (4u << 26) | ((vrt & 31u) << 21) | ((vra & 31u) << 16) | ((vrb & 31u) << 11) | (xo11 & 0x7FFu);
    }

    static uint encVA(uint vrt, uint vra, uint vrb, uint vrc, uint xo6) {
        return (4u << 26) | ((vrt & 31u) << 21) | ((vra & 31u) << 16) | ((vrb & 31u) << 11) |
               ((vrc & 31u) << 6) | (xo6 & 0x3Fu);
    }

    // ---- Instruction emitters ----
    void nop()                                        { emit(encD(24, 0, 0, 0)); }
    void addi(uint rt, uint ra, int si)               { emit(encD(14, rt, ra, si)); }
    void addis(uint rt, uint ra, int si)              { emit(encD(15, rt, ra, si)); }
    void li(uint rt, int si)                          { addi(rt, 0, si); }
    void lis(uint rt, int si)                         { addis(rt, 0, si); }
    void addic(uint rt, uint ra, int si)              { emit(encD(12, rt, ra, si)); }
    void addic_(uint rt, uint ra, int si)             { emit(encD(13, rt, ra, si)); }
    void ori(uint ra, uint rs, uint ui)               { emit(encD(24, rs, ra, cast(int) ui)); }
    void oris(uint ra, uint rs, uint ui)              { emit(encD(25, rs, ra, cast(int) ui)); }
    void xori(uint ra, uint rs, uint ui)              { emit(encD(26, rs, ra, cast(int) ui)); }
    void xoris(uint ra, uint rs, uint ui)             { emit(encD(27, rs, ra, cast(int) ui)); }
    void andi_(uint ra, uint rs, uint ui)             { emit(encD(28, rs, ra, cast(int) ui)); }
    void andis_(uint ra, uint rs, uint ui)            { emit(encD(29, rs, ra, cast(int) ui)); }

    void li32(uint rt, uint val) {
        if (cast(int) val >= -32768 && cast(int) val <= 32767) {
            li(rt, cast(int) val);
        } else {
            lis(rt, cast(short)(val >> 16));
            if ((val & 0xFFFFu) != 0u) ori(rt, rt, val & 0xFFFFu);
            rldicl(rt, rt, 0, 32); // zero-extend 32-bit unsigned
        }
    }

    void li64(uint rt, ulong val) {
        long sval = cast(long) val;
        if (sval >= -32768 && sval <= 32767) {
            li(rt, cast(int) sval);
            return;
        }
        if ((val >> 32) == 0UL) {
            li32(rt, cast(uint) val);
            return;
        }
        uint hi = cast(uint)(val >> 32);
        uint lo = cast(uint) val;
        lis(rt, cast(short)(hi >> 16));
        ori(rt, rt, hi & 0xFFFFu);
        rldicr(rt, rt, 32, 31);
        oris(rt, rt, lo >> 16);
        ori(rt, rt, lo & 0xFFFFu);
    }

    void add(uint rt, uint ra, uint rb)               { emit(encXO(rt, ra, rb, false, 266, false)); }
    void add_(uint rt, uint ra, uint rb)              { emit(encXO(rt, ra, rb, false, 266, true)); }
    void addo_(uint rt, uint ra, uint rb)             { emit(encXO(rt, ra, rb, true,  266, true)); }
    void addc(uint rt, uint ra, uint rb)              { emit(encXO(rt, ra, rb, false, 10,  false)); }
    void adde(uint rt, uint ra, uint rb)              { emit(encXO(rt, ra, rb, false, 138, false)); }
    void subf(uint rt, uint ra, uint rb)              { emit(encXO(rt, ra, rb, false, 40,  false)); }
    void subf_(uint rt, uint ra, uint rb)             { emit(encXO(rt, ra, rb, false, 40,  true)); }
    void subfc(uint rt, uint ra, uint rb)             { emit(encXO(rt, ra, rb, false, 8,   false)); }
    void subfe(uint rt, uint ra, uint rb)             { emit(encXO(rt, ra, rb, false, 136, false)); }
    void neg(uint rt, uint ra)                        { emit(encXO(rt, ra, 0,  false, 104, false)); }
    void mulld(uint rt, uint ra, uint rb)             { emit(encXO(rt, ra, rb, false, 233, false)); }
    void mullw(uint rt, uint ra, uint rb)             { emit(encXO(rt, ra, rb, false, 235, false)); }
    void mulhd(uint rt, uint ra, uint rb)             { emit(encXO(rt, ra, rb, false, 73,  false)); }
    void mulhdu(uint rt, uint ra, uint rb)            { emit(encXO(rt, ra, rb, false, 9,   false)); }
    void divd(uint rt, uint ra, uint rb)              { emit(encXO(rt, ra, rb, false, 489, false)); }

    void and(uint ra, uint rs, uint rb)               { emit(encX(31, rs, ra, rb, 28,  false)); }
    void and_(uint ra, uint rs, uint rb)              { emit(encX(31, rs, ra, rb, 28,  true)); }
    void or(uint ra, uint rs, uint rb)                { emit(encX(31, rs, ra, rb, 444, false)); }
    void mr(uint ra, uint rs)                         { or(ra, rs, rs); }
    void xor(uint ra, uint rs, uint rb)               { emit(encX(31, rs, ra, rb, 316, false)); }
    void extsw(uint ra, uint rs)                      { emit(encX(31, rs, ra, 0,  986, false)); }
    void cntlzd(uint ra, uint rs)                     { emit(encX(31, rs, ra, 0,  58,  false)); }
    void popcntd(uint ra, uint rs)                    { emit(encX(31, rs, ra, 0,  506, false)); }
    void sradi(uint ra, uint rs, uint sh) {
        emit((31u << 26) | ((rs & 31u) << 21) | ((ra & 31u) << 16) | ((sh & 31u) << 11) |
             (413u << 2) | (((sh >> 5) & 1u) << 1));
    }

    void rlwinm(uint ra, uint rs, uint sh, uint mb, uint me)  { emit(encM(21, rs, ra, sh, mb, me, false)); }
    void rlwinm_(uint ra, uint rs, uint sh, uint mb, uint me) { emit(encM(21, rs, ra, sh, mb, me, true)); }
    void rlwimi(uint ra, uint rs, uint sh, uint mb, uint me)  { emit(encM(20, rs, ra, sh, mb, me, false)); }
    void rlwnm(uint ra, uint rs, uint rb, uint mb, uint me)   { emit(encM(23, rs, ra, rb, mb, me, false)); }
    void rldicl(uint ra, uint rs, uint sh, uint mb)           { emit(encMD(rs, ra, sh, mb, 0, false)); }
    void rldicr(uint ra, uint rs, uint sh, uint me)           { emit(encMD(rs, ra, sh, me, 1, false)); }
    void rldic(uint ra, uint rs, uint sh, uint mb)            { emit(encMD(rs, ra, sh, mb, 2, false)); }
    void rldimi(uint ra, uint rs, uint sh, uint mb)           { emit(encMD(rs, ra, sh, mb, 3, false)); }

    void cmpd(uint bf, uint ra, uint rb)              { emit(encX(31, (bf << 2) | 1u, ra, rb, 0)); }
    void cmpw(uint bf, uint ra, uint rb)              { emit(encX(31, (bf << 2),      ra, rb, 0)); }
    void cmpld(uint bf, uint ra, uint rb)             { emit(encX(31, (bf << 2) | 1u, ra, rb, 32)); }
    void cmplw(uint bf, uint ra, uint rb)             { emit(encX(31, (bf << 2),      ra, rb, 32)); }
    void cmpdi(uint bf, uint ra, int si)              { emit(encD(11, (bf << 2) | 1u, ra, si)); }
    void cmpwi(uint bf, uint ra, int si)              { emit(encD(11, (bf << 2),      ra, si)); }
    void cmpldi(uint bf, uint ra, uint ui)            { emit(encD(10, (bf << 2) | 1u, ra, cast(int) ui)); }
    void cmplwi(uint bf, uint ra, uint ui)            { emit(encD(10, (bf << 2),      ra, cast(int) ui)); }

    void crand(uint bt, uint ba, uint bb)             { emit(encX(19, bt, ba, bb, 257)); }
    void cror(uint bt, uint ba, uint bb)              { emit(encX(19, bt, ba, bb, 449)); }
    void crxor(uint bt, uint ba, uint bb)             { emit(encX(19, bt, ba, bb, 193)); }
    void mcrf(uint bf, uint bfa)                      { emit(encX(19, bf << 2, bfa << 2, 0, 0)); }
    void mfcr(uint rt)                                { emit(encX(31, rt, 0, 0, 19)); }

    static uint encodeSpr(uint spr) { return ((spr & 31u) << 5) | ((spr >> 5) & 31u); }
    void mfspr(uint rt, uint spr) {
        uint s = encodeSpr(spr);
        emit((31u << 26) | ((rt & 31u) << 21) | (s << 11) | (339u << 1));
    }
    void mtspr(uint spr, uint rs) {
        uint s = encodeSpr(spr);
        emit((31u << 26) | ((rs & 31u) << 21) | (s << 11) | (467u << 1));
    }
    void mflr(uint rt)   { mfspr(rt, SPR_LR); }
    void mtlr(uint rs)   { mtspr(SPR_LR, rs); }
    void mfctr(uint rt)  { mfspr(rt, SPR_CTR); }
    void mtctr(uint rs)  { mtspr(SPR_CTR, rs); }
    void mfxer(uint rt)  { mfspr(rt, SPR_XER); }
    void mtxer(uint rs)  { mtspr(SPR_XER, rs); }

    void lbz(uint rt, int d, uint ra)                 { emit(encD(34, rt, ra, d)); }
    void lbzx(uint rt, uint ra, uint rb)              { emit(encX(31, rt, ra, rb, 87)); }
    void lhz(uint rt, int d, uint ra)                 { emit(encD(40, rt, ra, d)); }
    void lwz(uint rt, int d, uint ra)                 { emit(encD(32, rt, ra, d)); }
    void lwzx(uint rt, uint ra, uint rb)              { emit(encX(31, rt, ra, rb, 23)); }
    void lwbrx(uint rt, uint ra, uint rb)             { emit(encX(31, rt, ra, rb, 534)); }
    void ldbrx(uint rt, uint ra, uint rb)             { emit(encX(31, rt, ra, rb, 532)); }
    void ld(uint rt, int ds, uint ra)                 { emit(encDS(58, rt, ra, ds, 0)); }
    void lwa(uint rt, int ds, uint ra)                { emit(encDS(58, rt, ra, ds, 2)); }
    void ldx(uint rt, uint ra, uint rb)               { emit(encX(31, rt, ra, rb, 21)); }

    void stb(uint rs, int d, uint ra)                 { emit(encD(38, rs, ra, d)); }
    void sth(uint rs, int d, uint ra)                 { emit(encD(44, rs, ra, d)); }
    void stw(uint rs, int d, uint ra)                 { emit(encD(36, rs, ra, d)); }
    void stwx(uint rs, uint ra, uint rb)              { emit(encX(31, rs, ra, rb, 151)); }
    void stwbrx(uint rs, uint ra, uint rb)            { emit(encX(31, rs, ra, rb, 662)); }
    void stdbrx(uint rs, uint ra, uint rb)            { emit(encX(31, rs, ra, rb, 660)); }
    void std(uint rs, int ds, uint ra)                { emit(encDS(62, rs, ra, ds, 0)); }
    void stdu(uint rs, int ds, uint ra)               { emit(encDS(62, rs, ra, ds, 1)); }
    void stdx(uint rs, uint ra, uint rb)              { emit(encX(31, rs, ra, rb, 149)); }

    void lxvd2x(uint xt, uint ra, uint rb)            { emit(encXX1(xt, ra, rb, 844)); }
    void stxvd2x(uint xs, uint ra, uint rb)           { emit(encXX1(xs, ra, rb, 972)); }
    void lxvx(uint xt, uint ra, uint rb)              { emit(encXX1(xt, ra, rb, 268)); }
    void stxvx(uint xs, uint ra, uint rb)             { emit(encXX1(xs, ra, rb, 396)); }
    void mtvsrd(uint xt, uint ra)                     { emit(encXX1(xt, ra, 0,  179)); }
    void mfvsrd(uint ra, uint xs)                     { emit(encXX1(xs, ra, 0,  51)); }
    void vadduwm(uint vrt, uint vra, uint vrb)        { emit(encVX(vrt, vra, vrb, 128)); }
    void vsubuwm(uint vrt, uint vra, uint vrb)        { emit(encVX(vrt, vra, vrb, 1152)); }
    void vmuluwm(uint vrt, uint vra, uint vrb)        { emit(encVX(vrt, vra, vrb, 137)); }
    void vxor(uint vrt, uint vra, uint vrb)           { emit(encVX(vrt, vra, vrb, 1220)); }
    void vperm(uint vrt, uint vra, uint vrb, uint vrc){ emit(encVA(vrt, vra, vrb, vrc, 43)); }
    void xxlxor(uint xt, uint xa, uint xb)            { emit(encXX3(xt, xa, xb, 0x9Au)); }
    void xxlnor(uint xt, uint xa, uint xb)            { emit(encXX3(xt, xa, xb, 0xA2u)); }
    void xxswapd(uint xt, uint xa)                    { emit(encXX3Perm(xt, xa, xa, 2u)); }
}

// =========================================================================
// Program 1: Bitfield Packer, Base64 Codec, & Reflected IEEE CRC-32
// =========================================================================
void assembleProgram1(PpcState* st) {
    // Populate Base64 encode/decode tables in guest RAM
    static immutable char[64] B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    for (uint i = 0; i < 64u; i++) {
        st.writeU8(P1_B64_ENC_TBL + i, cast(ubyte) B64[i]);
    }
    for (uint i = 0; i < 256u; i++) {
        st.writeU8(P1_B64_DEC_TBL + i, 0xFF);
    }
    for (uint i = 0; i < 64u; i++) {
        st.writeU8(P1_B64_DEC_TBL + cast(ubyte) B64[i], cast(ubyte) i);
    }

    PpcAsm a;
    a.begin(st, ADDR_PROG1);

    uint lblPackLoop  = a.newLabel();
    uint lblPackOk    = a.newLabel();
    uint lblFail      = a.newLabel();
    uint lblEncLoop   = a.newLabel();
    uint lblDecLoop   = a.newLabel();
    uint lblRtLoop    = a.newLabel();
    uint lblRtOk      = a.newLabel();
    uint lblCrcOuter  = a.newLabel();
    uint lblCrcInner  = a.newLabel();
    uint lblCrcNoPoly = a.newLabel();

    a.li64(1, INITIAL_SP);
    a.li(0, 0);

    // Accumulators: r24:r25 = 128-bit sum via ADDC/ADDE, r26 = popcnt sum, r27 = clz sum
    a.li(24, 0);
    a.li(25, 0);
    a.li(26, 0);
    a.li(27, 0);

    // Pointers: r28 = P1_PACKED_BASE, r29 = P1_BE_BASE
    a.li64(28, P1_PACKED_BASE);
    a.li64(29, P1_BE_BASE);

    // Test OE=1 overflow once on XER, verify CR0.SO, then clear XER
    uint lblOvOk = a.newLabel();
    a.li64(5, 0x7FFF_FFFF_FFFF_FFFFUL);
    a.li(6, 1);
    a.addo_(7, 5, 6);
    a.bso(0, lblOvOk);
    a.b(lblFail);
    a.bind(lblOvOk);
    a.mtxer(0); // clear XER (SO/OV/CA) since r0 == 0

    // Part 1A: 24 records packed with RLWIMI/RLDIC/RLDIMI, unpacked with RLWINM/RLDICL/RLWNM
    a.li(14, 0); // i = 0..23
    a.li(5, 24);
    a.mtctr(5);

    a.bind(lblPackLoop);
    // tag (r7) = (i * 13 + 7) & 0x3F
    a.li(6, 13);
    a.mulld(7, 14, 6);
    a.addi(7, 7, 7);
    a.andi_(7, 7, 0x3Fu);

    // flags (r8) = (i ^ 0xA) & 0xF
    a.xori(8, 14, 0xAu);
    a.andi_(8, 8, 0xFu);

    // seq (r9) = (i * 37 + 19) & 0x3FF
    a.li(6, 37);
    a.mulld(9, 14, 6);
    a.addi(9, 9, 19);
    a.andi_(9, 9, 0x3FFu);

    // payload (r10) = (i * 251 + 103) & 0xFFF
    a.li(6, 251);
    a.mulld(10, 14, 6);
    a.addi(10, 10, 103);
    a.andi_(10, 10, 0xFFFu);

    // hi32 (r11) = ((i * 0x9E3779B1) ^ 0xA5A55A5A) & 0xFFFF_FFFF
    a.li64(6, 0x9E37_79B1UL);
    a.mulld(11, 14, 6);
    a.li64(6, 0xA5A5_5A5AUL);
    a.xor(11, 11, 6);
    a.rldicl(11, 11, 0, 32);

    // Pack low 32 bits into r15 via RLWIMI
    a.mr(15, 10);                  // payload in bits 20..31
    a.rlwimi(15, 9,  12, 10, 19);  // seq in bits 10..19
    a.rlwimi(15, 8,  22, 6,  9);   // flags in bits 6..9
    a.rlwimi(15, 7,  26, 0,  5);   // tag in bits 0..5

    // Pack 64-bit descriptor into r16 via RLDICL + RLDIMI
    a.rldicl(16, 15, 0, 32);
    a.rldimi(16, 11, 32, 0);

    // Store LE 64-bit at P1_PACKED_BASE + i*8, and BE 32-bit via STWBRX at P1_BE_BASE + i*4
    a.rldic(12, 14, 3, 29); // r12 = i * 8
    a.stdx(16, 28, 12);
    a.rldic(13, 14, 2, 30); // r13 = i * 4
    a.stwbrx(15, 29, 13);
    a.lwbrx(21, 29, 13);    // read back byte-reversed word -> must equal r15
    a.cmplw(0, 21, 15);
    a.bne(0, lblFail);

    // Unpack r16 using RLWINM & RLDICL
    a.rlwinm(17, 16, 6,  26, 31); // tag
    a.rlwinm(18, 16, 10, 28, 31); // flags
    a.rlwinm(19, 16, 20, 22, 31); // seq
    a.rlwinm(20, 16, 0,  20, 31); // payload
    a.rldicl(22, 16, 32, 32);     // hi32

    // Multi-CR verification across CR1..CR5 + CRAND + MCRF
    a.cmpld(1, 17, 7);
    a.cmpld(2, 18, 8);
    a.cmpld(3, 19, 9);
    a.cmpld(4, 20, 10);
    a.cmpld(5, 22, 11);
    a.crand(30, 6, 10);   // CR7.EQ = CR1.EQ & CR2.EQ
    a.crand(30, 30, 14);  // &= CR3.EQ
    a.crand(30, 30, 18);  // &= CR4.EQ
    a.crand(30, 30, 22);  // &= CR5.EQ
    a.mcrf(6, 7);         // CR6 = CR7
    a.beq(6, lblPackOk);
    a.b(lblFail);
    a.bind(lblPackOk);

    // Exercise RLWNM, RLDICR, POPCNTD, CNTLZD, ADDC/ADDE
    a.andi_(6, 14, 15u);
    a.rlwnm(23, 16, 6, 8, 23); // rotate low 32 of r16 by (i&15), mask middle 16 bits
    a.rldicr(22, 23, 16, 47);  // shift left 16
    a.xor(23, 16, 22);
    a.popcntd(6, 23);
    a.add(26, 26, 6);
    a.cntlzd(6, 23);
    a.add(27, 27, 6);
    a.addc(24, 24, 23);
    a.adde(25, 25, 0);         // propagate carry into r25 (r0 == 0)

    a.addi(14, 14, 1);
    a.bdnz(lblPackLoop);

    // Part 1B: Base64 encode 96 bytes (P1_PACKED_BASE) -> 128 bytes (P1_B64_OUT)
    a.li64(14, P1_PACKED_BASE);
    a.li64(15, P1_B64_OUT);
    a.li64(16, P1_B64_ENC_TBL);
    a.li(5, 32);
    a.mtctr(5);

    a.bind(lblEncLoop);
    a.lbz(6, 0, 14);
    a.lbz(7, 1, 14);
    a.lbz(8, 2, 14);
    a.mr(9, 8);
    a.rlwimi(9, 7, 8, 16, 23);
    a.rlwimi(9, 6, 16, 8, 15);
    a.rlwinm(17, 9, 14, 26, 31);
    a.rlwinm(18, 9, 20, 26, 31);
    a.rlwinm(19, 9, 26, 26, 31);
    a.rlwinm(20, 9, 0,  26, 31);
    a.lbzx(17, 16, 17);
    a.lbzx(18, 16, 18);
    a.lbzx(19, 16, 19);
    a.lbzx(20, 16, 20);
    a.stb(17, 0, 15);
    a.stb(18, 1, 15);
    a.stb(19, 2, 15);
    a.stb(20, 3, 15);
    a.addi(14, 14, 3);
    a.addi(15, 15, 4);
    a.bdnz(lblEncLoop);

    // Base64 decode 128 bytes (P1_B64_OUT) -> 96 bytes (P1_B64_RT)
    a.li64(14, P1_B64_OUT);
    a.li64(15, P1_B64_RT);
    a.li64(16, P1_B64_DEC_TBL);
    a.li(5, 32);
    a.mtctr(5);

    a.bind(lblDecLoop);
    a.lbz(6, 0, 14);
    a.lbz(7, 1, 14);
    a.lbz(8, 2, 14);
    a.lbz(9, 3, 14);
    a.lbzx(6, 16, 6);
    a.lbzx(7, 16, 7);
    a.lbzx(8, 16, 8);
    a.lbzx(9, 16, 9);
    a.mr(10, 9);
    a.rlwimi(10, 8, 6,  20, 25);
    a.rlwimi(10, 7, 12, 14, 19);
    a.rlwimi(10, 6, 18, 8,  13);
    a.rlwinm(17, 10, 16, 24, 31); // b0 = bits 16..23
    a.rlwinm(18, 10, 24, 24, 31); // b1 = bits 8..15
    a.rlwinm(19, 10, 0,  24, 31); // b2 = bits 0..7
    a.stb(17, 0, 15);
    a.stb(18, 1, 15);
    a.stb(19, 2, 15);
    a.addi(14, 14, 4);
    a.addi(15, 15, 3);
    a.bdnz(lblDecLoop);

    // Verify Base64 roundtrip: 24 x 32-bit words (96 bytes)
    a.li64(14, P1_PACKED_BASE);
    a.li64(15, P1_B64_RT);
    a.li(5, 24);
    a.mtctr(5);

    a.bind(lblRtLoop);
    a.lwz(6, 0, 14);
    a.lwz(7, 0, 15);
    a.cmplw(0, 6, 7);
    a.beq(0, lblRtOk);
    a.b(lblFail);
    a.bind(lblRtOk);
    a.addi(14, 14, 4);
    a.addi(15, 15, 4);
    a.bdnz(lblRtLoop);

    // Part 1C: IEEE CRC-32 (0xEDB88320) over 128 bytes of P1_B64_OUT
    a.li64(14, P1_B64_OUT);
    a.li64(15, 0xFFFF_FFFFUL); // crc
    a.li64(16, 0xEDB8_8320UL); // reflected poly
    a.li(17, 128);             // byte countdown

    a.bind(lblCrcOuter);
    a.lbz(6, 0, 14);
    a.xor(15, 15, 6);
    a.li(5, 8);
    a.mtctr(5);

    a.bind(lblCrcInner);
    a.andi_(7, 15, 1u);
    a.rlwinm(15, 15, 31, 1, 31); // crc >>>= 1
    a.beq(0, lblCrcNoPoly);
    a.xor(15, 15, 16);
    a.bind(lblCrcNoPoly);
    a.bdnz(lblCrcInner);

    a.addi(14, 14, 1);
    a.addic_(17, 17, -1);
    a.bne(0, lblCrcOuter);

    a.li64(6, 0xFFFF_FFFFUL);
    a.xor(15, 15, 6);
    a.rldicl(15, 15, 0, 32);

    // Write summary at P1_SUMMARY
    a.li64(28, P1_SUMMARY);
    a.std(15, 0,  28); // CRC-32
    a.std(24, 8,  28); // 128-bit acc lo
    a.std(25, 16, 28); // 128-bit acc hi
    a.std(26, 24, 28); // popcnt sum
    a.std(27, 32, 28); // cntlzd sum
    a.li(3, 1);
    a.std(3,  40, 28);
    a.blr();

    a.bind(lblFail);
    a.li64(28, P1_SUMMARY);
    a.li(3, 0);
    a.std(3, 40, 28);
    a.blr();

    a.patchFixups();
}

// =========================================================================
// Program 2: Recursive QuickSort + Binary Search (BL/BLR + Stack Frames)
// =========================================================================
void assembleProgram2(PpcState* st) {
    PpcAsm a;
    a.begin(st, ADDR_PROG2);

    uint lblGenLoop    = a.newLabel();
    uint lblSortCheck  = a.newLabel();
    uint lblSortOk     = a.newLabel();
    uint lblSearchLoop = a.newLabel();
    uint lblSearchOk   = a.newLabel();
    uint lblFail       = a.newLabel();

    uint fnQuickSort   = a.newLabel();
    uint fnBinSearch   = a.newLabel();

    // Entry: save initial HALT_LR on stack so BL calls can safely overwrite LR
    a.li64(1, INITIAL_SP);
    a.stdu(1, -32, 1);
    a.mflr(0);
    a.std(0, 16, 1);
    a.li64(20, P2_ARRAY_BASE);
    a.li64(21, 0x9E37_79B9_7F4A_7C15UL); // PRNG state
    a.li64(22, 6364136223846793005UL);
    a.li64(23, 1442695040888963407UL);

    a.li(5, 256);
    a.mtctr(5);
    a.li(14, 0);
    a.bind(lblGenLoop);
    a.mulld(21, 21, 22);
    a.add(21, 21, 23);
    a.mulhd(6, 21, 22);
    a.xor(6, 6, 21);
    a.sradi(7, 6, 17);
    a.xor(6, 6, 7);
    a.rldic(8, 14, 3, 29); // offset = i * 8
    a.stdx(6, 20, 8);
    a.addi(14, 14, 1);
    a.bdnz(lblGenLoop);

    // Save 16 target keys (every 16th element) to P2_KEYS_BASE before sorting
    a.li64(24, P2_KEYS_BASE);
    uint lblSaveKeys = a.newLabel();
    a.li(5, 16);
    a.mtctr(5);
    a.li(14, 0);
    a.bind(lblSaveKeys);
    a.rldic(8, 14, 7, 25); // (i * 16) * 8 = i * 128
    a.ldx(6, 20, 8);
    a.rldic(9, 14, 3, 29); // i * 8
    a.stdx(6, 24, 9);
    a.addi(14, 14, 1);
    a.bdnz(lblSaveKeys);

    // Call quicksort(P2_ARRAY_BASE, 0, 255)
    a.mr(3, 20);
    a.li(4, 0);
    a.li(5, 255);
    a.bl(fnQuickSort);

    // Verify sorted order: 255 adjacent pairs
    a.li64(20, P2_ARRAY_BASE);
    a.li(5, 255);
    a.mtctr(5);
    a.li(14, 0);
    a.bind(lblSortCheck);
    a.rldicr(8, 14, 3, 60);
    a.ldx(6, 20, 8);
    a.addi(9, 8, 8);
    a.ldx(7, 20, 9);
    a.cmpd(2, 6, 7);
    a.ble(2, lblSortOk);
    a.b(lblFail);
    a.bind(lblSortOk);
    a.addi(14, 14, 1);
    a.bdnz(lblSortCheck);

    // Run 16 binary searches for saved keys -> verify arr[idx] == key, store idx to P2_PROBE_BASE
    a.li64(24, P2_KEYS_BASE);
    a.li64(25, P2_PROBE_BASE);
    a.li(14, 0);
    a.bind(lblSearchLoop);
    a.rldic(8, 14, 3, 29);
    a.ldx(26, 24, 8); // target key
    a.li64(3, P2_ARRAY_BASE);
    a.li(4, 0);
    a.li(5, 255);
    a.mr(6, 26);
    a.bl(fnBinSearch);
    a.cmpdi(0, 3, 0);
    a.blt(0, lblFail);
    // Verify arr[r3] == key
    a.rldic(9, 3, 3, 29);
    a.li64(20, P2_ARRAY_BASE);
    a.ldx(10, 20, 9);
    a.cmpd(3, 10, 26);
    a.beq(3, lblSearchOk);
    a.b(lblFail);
    a.bind(lblSearchOk);
    a.rldic(8, 14, 3, 29);
    a.stdx(3, 25, 8);
    a.addi(14, 14, 1);
    a.cmpdi(4, 14, 16);
    a.blt(4, lblSearchLoop);

    // Store summary at P2_SUMMARY: min, max, median, pass=1
    a.li64(20, P2_ARRAY_BASE);
    a.li64(28, P2_SUMMARY);
    a.ld(6, 0, 20);
    a.std(6, 0, 28);       // min
    a.ld(7, 255 * 8, 20);
    a.std(7, 8, 28);       // max
    a.ld(8, 128 * 8, 20);
    a.std(8, 16, 28);      // median
    a.li(3, 1);
    a.std(3, 24, 28);
    a.ld(0, 16, 1);
    a.mtlr(0);
    a.addi(1, 1, 32);
    a.blr();

    a.bind(lblFail);
    a.li64(28, P2_SUMMARY);
    a.li(3, 0);
    a.std(3, 24, 28);
    a.ld(0, 16, 1);
    a.mtlr(0);
    a.addi(1, 1, 32);
    a.blr();

    // ---- Subroutine: quicksort(r3=arr, r4=lo, r5=hi) ----
    // Stack frame (80 bytes):
    //   16(r1): saved r26 (arr)
    //   24(r1): saved r27 (lo)
    //   32(r1): saved r28 (hi)
    //   40(r1): saved r29 (pivot_idx / i)
    //   48(r1): saved r30 (j)
    //   56(r1): saved r31 (pivot)
    //   64(r1): saved LR
    a.bind(fnQuickSort);
    uint lblQsDone = a.newLabel();
    uint lblQsLoop = a.newLabel();
    uint lblQsSkip = a.newLabel();

    a.cmpd(0, 4, 5);
    a.bge(0, lblQsDone);

    a.stdu(1, -80, 1);
    a.mflr(0);
    a.std(0,  64, 1);
    a.std(26, 16, 1);
    a.std(27, 24, 1);
    a.std(28, 32, 1);
    a.std(29, 40, 1);
    a.std(30, 48, 1);
    a.std(31, 56, 1);

    a.mr(26, 3); // arr
    a.mr(27, 4); // lo
    a.mr(28, 5); // hi

    // mid = (lo + hi) >> 1; swap arr[mid] and arr[hi]
    a.add(6, 27, 28);
    a.sradi(6, 6, 1);
    a.rldic(7, 6,  3, 29); // mid*8
    a.rldic(8, 28, 3, 29); // hi*8
    a.ldx(9,  26, 7);
    a.ldx(31, 26, 8);      // temp = arr[hi]
    a.stdx(9,  26, 8);     // arr[hi] = arr[mid] (pivot!)
    a.stdx(31, 26, 7);     // arr[mid] = old arr[hi]
    a.mr(31, 9);           // r31 = pivot

    a.mr(29, 27); // i = lo
    a.mr(30, 27); // j = lo

    a.bind(lblQsLoop);
    a.cmpd(1, 30, 28);
    a.bge(1, lblQsSkip); // j >= hi -> break
    a.rldic(7, 30, 3, 29);
    a.ldx(9, 26, 7);     // val = arr[j]
    a.cmpd(2, 9, 31);
    uint lblQsNoSwap = a.newLabel();
    a.bgt(2, lblQsNoSwap);
    // swap arr[i] and arr[j]
    a.rldic(8, 29, 3, 29);
    a.ldx(10, 26, 8);
    a.stdx(9,  26, 8);
    a.stdx(10, 26, 7);
    a.addi(29, 29, 1);   // i++
    a.bind(lblQsNoSwap);
    a.addi(30, 30, 1);   // j++
    a.b(lblQsLoop);

    a.bind(lblQsSkip);
    // swap arr[i] and arr[hi]
    a.rldic(7, 29, 3, 29);
    a.rldic(8, 28, 3, 29);
    a.ldx(9,  26, 7);
    a.ldx(10, 26, 8);
    a.stdx(10, 26, 7);
    a.stdx(9,  26, 8);

    // quicksort(arr, lo, i - 1)
    a.mr(3, 26);
    a.mr(4, 27);
    a.addi(5, 29, -1);
    a.bl(fnQuickSort);

    // quicksort(arr, i + 1, hi)
    a.mr(3, 26);
    a.addi(4, 29, 1);
    a.mr(5, 28);
    a.bl(fnQuickSort);

    a.ld(31, 56, 1);
    a.ld(30, 48, 1);
    a.ld(29, 40, 1);
    a.ld(28, 32, 1);
    a.ld(27, 24, 1);
    a.ld(26, 16, 1);
    a.ld(0,  64, 1);
    a.mtlr(0);
    a.addi(1, 1, 80);

    a.bind(lblQsDone);
    a.blr();

    // ---- Subroutine: binary_search(r3=arr, r4=lo, r5=hi, r6=key) -> r3=idx or -1 ----
    a.bind(fnBinSearch);
    uint lblBsLoop   = a.newLabel();
    uint lblBsMiss   = a.newLabel();
    uint lblBsRight  = a.newLabel();
    uint lblBsFound  = a.newLabel();

    a.bind(lblBsLoop);
    a.cmpd(0, 4, 5);
    a.bgt(0, lblBsMiss);
    a.add(7, 4, 5);
    a.sradi(7, 7, 1);     // mid
    a.rldic(8, 7, 3, 29); // mid * 8
    a.ldx(9, 3, 8);       // val = arr[mid]
    a.cmpd(1, 9, 6);
    a.beq(1, lblBsFound);
    a.blt(1, lblBsRight);
    a.addi(5, 7, -1);
    a.b(lblBsLoop);
    a.bind(lblBsRight);
    a.addi(4, 7, 1);
    a.b(lblBsLoop);
    a.bind(lblBsFound);
    a.mr(3, 7);
    a.blr();
    a.bind(lblBsMiss);
    a.li(3, -1);
    a.blr();

    a.patchFixups();
}

// =========================================================================
// Program 3: Vectorized Dot-Product & 16-Tap FIR Filter (CTR/BDNZ/VSX/VMX)
// =========================================================================
void assembleProgram3(PpcState* st) {
    // Initialize 256 x uint32 signal, 256 x uint32 weight, 16 x 4-splatted taps, and vperm masks
    for (uint i = 0; i < 256u; i++) {
        uint sig = (i * 2654435761u + 17u) & 0xFFFFu;
        uint wgt = ((i ^ 0x5Au) * 40503u + 11u) & 0xFFFFu;
        st.writeU32(P3_SIG_BASE + i * 4u, sig);
        st.writeU32(P3_WGT_BASE + i * 4u, wgt);
    }
    for (uint k = 0; k < 16u; k++) {
        uint tap = (k + 1u) * 31u + ((k & 3u) * 7u);
        for (uint lane = 0; lane < 4u; lane++) {
            st.writeU32(P3_TAPS_SPLAT + k * 16u + lane * 4u, tap);
        }
    }
    // vperm rotate-words-by-1 mask in Power BE byte indices:
    // Swap words (0,1,2,3) -> (1,2,3,0) in BE bytes:
    // BE bytes 0..3 = word0 -> pick word1 (4,5,6,7), ..., BE bytes 12..15 = word3 -> pick word0 (0,1,2,3)
    // Remember in LE memory, byte 0 of P3_VPERM_MASKS is le_byte[0] = be_byte[15]!
    // So write be_byte[0..15] into le_byte[15 - b]!
    static immutable ubyte[16] rotWordBeMask = [
        4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 0, 1, 2, 3
    ];
    for (uint b = 0; b < 16u; b++) {
        st.writeU8(P3_VPERM_MASKS + (15u - b), rotWordBeMask[b]);
    }

    PpcAsm a;
    a.begin(st, ADDR_PROG3);

    uint lblDotLoop   = a.newLabel();
    uint lblFirOuter  = a.newLabel();
    uint lblFirInner  = a.newLabel();
    uint lblPostLoop  = a.newLabel();
    uint lblPostCont  = a.newLabel();
    uint lblCase0     = a.newLabel();
    uint lblCase1     = a.newLabel();
    uint lblCase2     = a.newLabel();
    uint lblCase3     = a.newLabel();

    a.li64(1, INITIAL_SP);

    // Part 3A: 256-element 4-lane vector dot product via LXVD2X + VMULUWM + VADDUWM + BDNZ
    a.xxlxor(32, 32, 32); // vr0 = 0
    a.li64(4, P3_SIG_BASE);
    a.li64(5, P3_WGT_BASE);
    a.li(6, 0);
    a.li(7, 64);
    a.mtctr(7);

    a.bind(lblDotLoop);
    a.lxvd2x(33, 4, 6);
    a.lxvd2x(34, 5, 6);
    a.vmuluwm(3, 1, 2);
    a.vadduwm(0, 0, 3);
    a.addi(6, 6, 16);
    a.bdnz(lblDotLoop);

    // Horizontal 4-lane reduction via VPERM + VADDUWM + XXSWAPD + STXVD2X
    a.li64(8, P3_VPERM_MASKS);
    a.li(9, 0);
    a.lxvx(35, 8, 9);     // vr3 = rotate-word-by-1 vperm mask
    a.vperm(1, 0, 0, 3);  // vr1 = rot1(vr0)
    a.vadduwm(0, 0, 1);   // vr0 has (w0+w1, w1+w2, w2+w3, w3+w0)
    a.xxswapd(33, 32);    // vsr33 (vr1) = swap doublewords of vr0
    a.vadduwm(0, 0, 1);   // every lane now holds w0+w1+w2+w3!
    a.li64(10, P3_SUMMARY);
    a.stxvd2x(32, 10, 9); // store 16 bytes at P3_SUMMARY
    a.mfvsrd(18, 32);     // also read via MFVSRD into r18

    // Part 3B: 16-tap vectorized FIR filter over 60 x 4-sample output blocks (240 samples)
    a.li64(11, P3_FIR_OUT);
    a.li64(12, P3_TAPS_SPLAT);
    a.li(14, 0); // output block j = 0..59 (byte offset = j * 16)

    a.bind(lblFirOuter);
    a.vxor(0, 0, 0); // vr0 = 0
    a.mr(15, 14);    // signal offset = j * 16
    a.li(16, 0);     // tap offset = 0
    a.li(7, 16);
    a.mtctr(7);

    a.bind(lblFirInner);
    a.lxvx(33, 4, 15);  // vr1 = signal[4*j + k .. 4*j + k + 3]
    a.lxvx(34, 12, 16); // vr2 = [tap[k], tap[k], tap[k], tap[k]]
    a.vmuluwm(3, 1, 2);
    a.vadduwm(0, 0, 3);
    a.addi(15, 15, 4);  // +1 sample (4 bytes)
    a.addi(16, 16, 16); // +1 splatted vector (16 bytes)
    a.bdnz(lblFirInner);

    a.stxvx(32, 11, 14);
    a.addi(14, 14, 16);
    a.cmpdi(0, 14, 60 * 16);
    a.blt(0, lblFirOuter);

    // Part 3C: Computed dispatch via MTCTR + BCCTR & BDNZT/BDNZF over 60 FIR vectors
    // Populate jump table at runtime using PC-relative / fixed addresses
    a.li64(17, P3_JMPTBL);
    a.vxor(4, 4, 4); // vr4 accumulator = 0
    // We store the 4 case addresses into P3_JMPTBL after patching? We can emit label diffs?
    // Even cleaner: compute address of jump cases relative to ADDR_PROG3 or patch via fixups?
    // Wait: we can emit `bl` trick (`bl +4; mflr r20`) or pre-fill jump table?
    // Using `bl next; mflr r20` to get exact runtime PC, then adding offsets? Or just use `li64`?
    // Wait: at assembly time we don't know `lblCase0` yet until `bind`, UNLESS we place the 4 cases BEFORE the loop and jump over them with `b`!
    // Placing the 4 tiny case handlers right here (jumped over by `b`) lets us read `a.labels[lblCaseK]` directly!
    uint lblAfterCases = a.newLabel();
    a.b(lblAfterCases);

    a.bind(lblCase0);
    a.vadduwm(4, 4, 5);
    a.b(lblPostCont);

    a.bind(lblCase1);
    a.vsubuwm(4, 4, 5);
    a.b(lblPostCont);

    a.bind(lblCase2);
    a.vxor(4, 4, 5);
    a.b(lblPostCont);

    a.bind(lblCase3);
    a.xxlnor(37, 37, 37);
    a.vadduwm(4, 4, 5);
    a.b(lblPostCont);

    a.bind(lblAfterCases);
    a.li64(17, P3_JMPTBL);
    a.li64(6, a.labels[lblCase0]); a.std(6, 0,  17);
    a.li64(6, a.labels[lblCase1]); a.std(6, 8,  17);
    a.li64(6, a.labels[lblCase2]); a.std(6, 16, 17);
    a.li64(6, a.labels[lblCase3]); a.std(6, 24, 17);

    // Counted loop over 60 vectors using r14 index, dispatching via MTCTR + BCCTR
    // Save remaining count in r20 and also test BDNZT on a 16-iteration sub-loop!
    a.li(14, 0);
    a.li(20, 60);
    a.bind(lblPostLoop);
    a.rldic(6, 14, 4, 28); // r6 = j * 16
    a.lxvx(37, 11, 6);     // vr5 = FIR_OUT[j]
    a.andi_(7, 14, 3u);    // case = j & 3
    a.rldic(7, 7, 3, 29);  // case * 8
    a.ldx(8, 17, 7);
    a.mtctr(8);
    a.bctr();              // bcctr 20, 0

    a.bind(lblPostCont);
    a.addi(14, 14, 1);
    a.addic_(20, 20, -1);
    a.bne(0, lblPostLoop);

    // Exercise BDNZT (BO=8, decrement CTR and branch if CTR!=0 && CR0.EQ==1)
    a.li(7, 8);
    a.mtctr(7);
    a.li(9, 0);
    a.cmpdi(0, 9, 0); // CR0.EQ = 1
    uint lblBdnztLoop = a.newLabel();
    a.bind(lblBdnztLoop);
    a.addi(9, 9, 1);
    a.cmpdi(1, 9, 5); // leave CR0.EQ == 1, mutate CR1 instead!
    a.bdnzt(2u, lblBdnztLoop); // CR0.EQ (bit 2) stays 1 -> runs 8 times!

    // Store final vr4 digest and r18, r9 at P3_SUMMARY + 16
    a.li64(10, P3_SUMMARY);
    a.li(7, 16);
    a.stxvx(36, 10, 7); // P3_SUMMARY + 16..31
    a.std(18, 32, 10);
    a.std(9,  40, 10);
    a.li(3, 1);
    a.std(3,  48, 10);
    a.blr();

    a.patchFixups();
}
