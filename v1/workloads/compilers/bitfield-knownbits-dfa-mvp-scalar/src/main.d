module main;

import knownbits;
import ir_simplify;

extern(C) @nogc nothrow:

__gshared IRDag g_origDag;
__gshared IRDag g_simpDag;

private ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

private void buildBitfieldDag(IRDag* dag, uint variant) {
    dag.count = 0;
    // 0: Param x with high bits known 0 (fits in 15 bits, sign bit 15 is 0!)
    dag.nodes[0] = IRNode(Op.Param, 0, 0, 0, 0, KnownBits(~0x7FFFUL, 0x0010UL));
    // 1: Param y with lower 4 bits known 0 (16-byte aligned)
    dag.nodes[1] = IRNode(Op.Param, 0, 0, 0, 0, KnownBits(0x000FUL, 0x0100UL));
    // 2: Const 0xFFFF
    dag.nodes[2] = IRNode(Op.Const, 0, 0, 0, 0xFFFFUL, kbUnknown());
    // 3: Sext16(x) -> redundant since bit 15 is known 0 and upper bits known 0!
    dag.nodes[3] = IRNode(Op.Sext16, 0, 0, 0, 0, kbUnknown());
    // 4: And(3, 2) -> redundant mask
    dag.nodes[4] = IRNode(Op.And, 3, 2, 0, 0, kbUnknown());
    // 5: Shl(y, 4) -> lower 8 bits now known 0
    dag.nodes[5] = IRNode(Op.Shl, 1, 0, 4, 0, kbUnknown());
    // 6: Add(4, 5)
    dag.nodes[6] = IRNode(Op.Add, 4, 5, 0, 0, kbUnknown());
    // 7: Const 0x0F (low nibble mask)
    dag.nodes[7] = IRNode(Op.Const, 0, 0, 0, 0x0FUL, kbUnknown());
    // 8: And(5, 7) -> known 0!
    dag.nodes[8] = IRNode(Op.And, 5, 7, 0, 0, kbUnknown());
    // 9: Or(6, 8) -> simplifies to 6
    dag.nodes[9] = IRNode(Op.Or, 6, 8, 0, 0, kbUnknown());
    // 10: AShr(9, 2) -> if rootDemanded only asks low 20 bits & x/y constrained, or variant-dependent
    dag.nodes[10] = IRNode(Op.AShr, 9, 0, cast(ubyte)(1 + (variant & 3)), 0, kbUnknown());
    // 11: Const 0xFF
    dag.nodes[11] = IRNode(Op.Const, 0, 0, 0, 0xFFUL, kbUnknown());
    // 12: Sext8(x) -> sign bit 7 may vary, but if rootDemanded is 0xFF, Sext8 is redundant!
    dag.nodes[12] = IRNode(Op.Sext8, 0, 0, 0, 0, kbUnknown());
    // 13: Xor(10, 12)
    dag.nodes[13] = IRNode(Op.Xor, 10, 12, 0, 0, kbUnknown());
    // 14: Sub(13, 13) -> folds to 0
    dag.nodes[14] = IRNode(Op.Sub, 13, 13, 0, 0, kbUnknown());
    // 15: Or(13, 14)
    dag.nodes[15] = IRNode(Op.Or, 13, 14, 0, 0, kbUnknown());
    // 16: And(15, Const(0xFFFFF))
    dag.nodes[16] = IRNode(Op.Const, 0, 0, 0, (variant & 1) != 0 ? 0xFFFFUL : 0xFFUL, kbUnknown());
    dag.nodes[17] = IRNode(Op.And, 15, 16, 0, 0, kbUnknown());

    // Add extra bitfield packing chain based on variant
    dag.nodes[18] = IRNode(Op.Zext16, 17, 0, 0, 0, kbUnknown());
    dag.nodes[19] = IRNode(Op.Shl, 18, 0, cast(ubyte)(2 + (variant % 5)), 0, kbUnknown());
    dag.nodes[20] = IRNode(Op.Sext32, 19, 0, 0, 0, kbUnknown());
    dag.nodes[21] = IRNode(Op.Add, 20, 6, 0, 0, kbUnknown());

    dag.count = 22;
    dag.root = 21;
    dag.rootDemanded = (variant & 2) != 0 ? 0x00FFFFFFUL : 0x0000FFFFUL;
}

private ulong verifyKat() {
    KnownBits a = KnownBits(0x00FFUL, 0x0300UL);
    KnownBits b = KnownBits(0x000FUL, 0x0010UL);
    KnownBits sum = kbAddSub(true, a, b, true);
    // Low 4 bits are 0 + 0 = 0 -> known zero bitmask must include 0x0F
    if ((sum.zero & 0x0FUL) != 0x0FUL) return 0xDEAD0001UL;
    if (kbHasConflict(sum)) return 0xDEAD0002UL;

    buildBitfieldDag(&g_origDag, 0);
    g_simpDag = g_origDag; // triggers struct bulk-memory copy!
    SimplifyStats st = simplifyDag(&g_simpDag);
    if (st.collapsedSexts == 0 || st.collapsedToConst == 0) return 0xDEAD0003UL;

    // Verify soundness on concrete inputs matching KnownBits preconditions
    ulong[2] params = [0x1210UL, 0x4300UL];
    ulong origVal = evalDag(&g_origDag, params.ptr) & g_origDag.rootDemanded;
    ulong simpVal = evalDag(&g_simpDag, params.ptr) & g_origDag.rootDemanded;
    if (origVal != simpVal) return 0xDEAD0004UL;

    return 0;
}

ulong benchmark() {
    ulong err = verifyKat();
    if (err != 0) return err;

    ulong h = 0xcbf29ce484222325UL;
    KnownBits[MAX_NODES] known;
    ulong[MAX_NODES] demanded;

    uint rng = 0x9E3779B9U;
    for (uint v = 0; v < 32; v++) {
        buildBitfieldDag(&g_origDag, v);
        g_simpDag = g_origDag;
        SimplifyStats st = simplifyDag(&g_simpDag);

        computeForwardKnown(&g_simpDag, known.ptr);
        computeDemandedBits(&g_simpDag, known.ptr, demanded.ptr);

        h = fnv1a64(h, st.collapsedToConst);
        h = fnv1a64(h, st.collapsedMasks);
        h = fnv1a64(h, st.collapsedSexts);
        h = fnv1a64(h, st.convertedShifts);
        h = fnv1a64(h, st.algebraicFolded);
        h = fnv1a64(h, known[g_simpDag.root].zero);
        h = fnv1a64(h, known[g_simpDag.root].one);

        // Verify semantic equivalence across 4 random inputs matching param KnownBits
        for (uint s = 0; s < 4; s++) {
            rng ^= rng << 13;
            rng ^= rng >> 17;
            rng ^= rng << 5;
            ulong[2] params;
            params[0] = ((cast(ulong)rng) & ~g_origDag.nodes[0].initKnown.zero) | g_origDag.nodes[0].initKnown.one;
            rng ^= rng << 13;
            rng ^= rng >> 17;
            rng ^= rng << 5;
            params[1] = ((cast(ulong)rng) & ~g_origDag.nodes[1].initKnown.zero) | g_origDag.nodes[1].initKnown.one;

            ulong ov = evalDag(&g_origDag, params.ptr) & g_origDag.rootDemanded;
            ulong sv = evalDag(&g_simpDag, params.ptr) & g_origDag.rootDemanded;
            if (ov != sv) return 0xDEAD0100UL + v;
            h = fnv1a64(h, sv);
        }
    }

    return h;
}
