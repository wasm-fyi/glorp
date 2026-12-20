module ir_simplify;

import knownbits;

extern(C) @nogc nothrow:

enum uint MAX_NODES = 128;

enum Op : ubyte {
    Param = 0,
    Const = 1,
    And = 2,
    Or = 3,
    Xor = 4,
    Add = 5,
    Sub = 6,
    Shl = 7,
    LShr = 8,
    AShr = 9,
    Sext8 = 10,
    Sext16 = 11,
    Sext32 = 12,
    Zext16 = 13,
    Copy = 14,
}

struct IRNode {
    Op op;
    ubyte lhs;
    ubyte rhs;
    ubyte shiftAmt;
    ulong imm;
    KnownBits initKnown;
}

struct IRDag {
    IRNode[MAX_NODES] nodes;
    uint count;
    ubyte root;
    ulong rootDemanded;
}

struct SimplifyStats {
    uint collapsedToConst;
    uint collapsedMasks;
    uint collapsedSexts;
    uint convertedShifts;
    uint algebraicFolded;
}

void computeForwardKnown(const IRDag* dag, KnownBits* outKnown) {
    for (uint i = 0; i < dag.count; i++) {
        const IRNode* n = &dag.nodes[i];
        KnownBits k;
        switch (n.op) {
            case Op.Param:
                k = n.initKnown;
                break;
            case Op.Const:
                k = kbConst(n.imm);
                break;
            case Op.And:
                k = kbAnd(outKnown[n.lhs], outKnown[n.rhs]);
                break;
            case Op.Or:
                k = kbOr(outKnown[n.lhs], outKnown[n.rhs]);
                break;
            case Op.Xor:
                k = kbXor(outKnown[n.lhs], outKnown[n.rhs]);
                break;
            case Op.Add:
                k = kbAddSub(true, outKnown[n.lhs], outKnown[n.rhs], true);
                break;
            case Op.Sub:
                k = kbAddSub(false, outKnown[n.lhs], outKnown[n.rhs], true);
                break;
            case Op.Shl:
                k = kbShl(outKnown[n.lhs], n.shiftAmt);
                break;
            case Op.LShr:
                k = kbLShr(outKnown[n.lhs], n.shiftAmt);
                break;
            case Op.AShr:
                k = kbAShr(outKnown[n.lhs], n.shiftAmt);
                break;
            case Op.Sext8:
                k = kbSext(outKnown[n.lhs], 8);
                break;
            case Op.Sext16:
                k = kbSext(outKnown[n.lhs], 16);
                break;
            case Op.Sext32:
                k = kbSext(outKnown[n.lhs], 32);
                break;
            case Op.Zext16:
                k = kbAnd(outKnown[n.lhs], kbConst(0xFFFFUL));
                break;
            case Op.Copy:
                k = outKnown[n.lhs];
                break;
            default:
                k = kbUnknown();
                break;
        }
        outKnown[i] = k;
    }
}

void computeDemandedBits(const IRDag* dag, const KnownBits* known, ulong* demanded) {
    for (uint i = 0; i < dag.count; i++) {
        demanded[i] = 0UL;
    }
    demanded[dag.root] = dag.rootDemanded;

    for (int idx = cast(int)dag.count - 1; idx >= 0; idx--) {
        uint i = cast(uint)idx;
        ulong dem = demanded[i];
        if (dem == 0UL) continue;

        const IRNode* n = &dag.nodes[i];
        switch (n.op) {
            case Op.And: {
                KnownBits kl = known[n.lhs];
                KnownBits kr = known[n.rhs];
                // Bits known zero in rhs are not demanded from lhs (and vice versa)
                demanded[n.lhs] |= dem & ~kr.zero;
                demanded[n.rhs] |= dem & ~kl.zero;
                break;
            }
            case Op.Or: {
                KnownBits kl = known[n.lhs];
                KnownBits kr = known[n.rhs];
                // Bits known one in rhs are not demanded from lhs
                demanded[n.lhs] |= dem & ~kr.one;
                demanded[n.rhs] |= dem & ~kl.one;
                break;
            }
            case Op.Xor:
                demanded[n.lhs] |= dem;
                demanded[n.rhs] |= dem;
                break;
            case Op.Add:
            case Op.Sub: {
                // Addition/subtraction demands bits up to the highest demanded bit
                uint msb = 0;
                ulong tmp = dem;
                while (tmp > 1UL) {
                    tmp >>= 1;
                    msb++;
                }
                ulong upToMsb = (msb == 63) ? ~0UL : ((1UL << (msb + 1)) - 1UL);
                demanded[n.lhs] |= upToMsb;
                demanded[n.rhs] |= upToMsb;
                break;
            }
            case Op.Shl:
                if (n.shiftAmt < 64) {
                    demanded[n.lhs] |= dem >> n.shiftAmt;
                }
                break;
            case Op.LShr:
                if (n.shiftAmt < 64) {
                    demanded[n.lhs] |= dem << n.shiftAmt;
                }
                break;
            case Op.AShr: {
                if (n.shiftAmt < 64) {
                    ulong sh = dem << n.shiftAmt;
                    ulong highMask = ~((~0UL) >> n.shiftAmt);
                    if ((dem & highMask) != 0UL) {
                        sh |= (1UL << 63);
                    }
                    demanded[n.lhs] |= sh;
                }
                break;
            }
            case Op.Sext8:
                demanded[n.lhs] |= (dem & 0xFFUL) | (((dem & ~0xFFUL) != 0UL) ? 0x80UL : 0UL);
                break;
            case Op.Sext16:
                demanded[n.lhs] |= (dem & 0xFFFFUL) | (((dem & ~0xFFFFUL) != 0UL) ? 0x8000UL : 0UL);
                break;
            case Op.Sext32:
                demanded[n.lhs] |= (dem & 0xFFFFFFFFUL) | (((dem & ~0xFFFFFFFFUL) != 0UL) ? 0x80000000UL : 0UL);
                break;
            case Op.Zext16:
                demanded[n.lhs] |= dem & 0xFFFFUL;
                break;
            case Op.Copy:
                demanded[n.lhs] |= dem;
                break;
            default:
                break;
        }
    }
}

SimplifyStats simplifyDag(IRDag* dag) {
    SimplifyStats stats = SimplifyStats(0, 0, 0, 0, 0);
    KnownBits[MAX_NODES] known;
    ulong[MAX_NODES] demanded;

    for (uint iter = 0; iter < MAX_NODES; iter++) {
        computeForwardKnown(dag, known.ptr);
        computeDemandedBits(dag, known.ptr, demanded.ptr);

        bool changed = false;
        for (uint i = 0; i < dag.count && !changed; i++) {
            IRNode* n = &dag.nodes[i];
            if (n.op == Op.Param || n.op == Op.Const) continue;

            ulong dem = demanded[i];
            KnownBits k = known[i];

            // Collapse completely known values or un-demanded bits
            if (kbIsConstant(k)) {
                n.op = Op.Const;
                n.imm = k.one;
                stats.collapsedToConst++;
                changed = true;
                continue;
            }
            if ((dem & ~k.zero) == 0UL) {
                n.op = Op.Const;
                n.imm = 0UL;
                stats.collapsedToConst++;
                changed = true;
                continue;
            }
            if ((dem & ~k.one) == 0UL) {
                n.op = Op.Const;
                n.imm = ~0UL;
                stats.collapsedToConst++;
                changed = true;
                continue;
            }

            if (n.op == Op.And) {
                KnownBits kl = known[n.lhs];
                KnownBits kr = known[n.rhs];
                if ((dem & ~kr.one & ~kl.zero) == 0UL) {
                    n.op = Op.Copy;
                    stats.collapsedMasks++;
                    changed = true;
                } else if ((dem & ~kl.one & ~kr.zero) == 0UL) {
                    n.op = Op.Copy;
                    n.lhs = n.rhs;
                    stats.collapsedMasks++;
                    changed = true;
                } else if (n.lhs == n.rhs) {
                    n.op = Op.Copy;
                    stats.algebraicFolded++;
                    changed = true;
                }
            } else if (n.op == Op.Or) {
                KnownBits kl = known[n.lhs];
                KnownBits kr = known[n.rhs];
                if ((dem & ~kr.zero & ~kl.one) == 0UL) {
                    n.op = Op.Copy;
                    stats.collapsedMasks++;
                    changed = true;
                } else if ((dem & ~kl.zero & ~kr.one) == 0UL) {
                    n.op = Op.Copy;
                    n.lhs = n.rhs;
                    stats.collapsedMasks++;
                    changed = true;
                }
            } else if (n.op == Op.Xor || n.op == Op.Sub) {
                if (n.lhs == n.rhs) {
                    n.op = Op.Const;
                    n.imm = 0UL;
                    stats.algebraicFolded++;
                    changed = true;
                }
            } else if (n.op == Op.Sext8 || n.op == Op.Sext16 || n.op == Op.Sext32) {
                ulong lowMask = (n.op == Op.Sext8) ? 0xFFUL : ((n.op == Op.Sext16) ? 0xFFFFUL : 0xFFFFFFFFUL);
                ulong signBit = (n.op == Op.Sext8) ? 0x80UL : ((n.op == Op.Sext16) ? 0x8000UL : 0x80000000UL);
                if ((dem & ~lowMask) == 0UL) {
                    n.op = Op.Copy;
                    stats.collapsedSexts++;
                    changed = true;
                } else if ((known[n.lhs].zero & signBit) != 0UL && (known[n.lhs].zero & ~lowMask) == ~lowMask) {
                    n.op = Op.Copy;
                    stats.collapsedSexts++;
                    changed = true;
                }
            } else if (n.op == Op.Zext16) {
                if ((dem & ~0xFFFFUL) == 0UL || (known[n.lhs].zero & ~0xFFFFUL) == ~0xFFFFUL) {
                    n.op = Op.Copy;
                    stats.collapsedSexts++;
                    changed = true;
                }
            } else if (n.op == Op.AShr) {
                ulong highMask = (n.shiftAmt == 0) ? 0UL : ~((~0UL) >> n.shiftAmt);
                if ((known[n.lhs].zero & (1UL << 63)) != 0UL || (dem & highMask) == 0UL) {
                    n.op = Op.LShr;
                    stats.convertedShifts++;
                    changed = true;
                }
            }
        }
        if (!changed) break;
    }

    return stats;
}

/// Concrete evaluation using actual sign-extension instructions (+sign-ext)
ulong evalDag(const IRDag* dag, const ulong* paramVals) {
    ulong[MAX_NODES] vals;
    uint pIdx = 0;
    for (uint i = 0; i < dag.count; i++) {
        const IRNode* n = &dag.nodes[i];
        ulong v = 0;
        switch (n.op) {
            case Op.Param:
                v = paramVals[pIdx++];
                break;
            case Op.Const:
                v = n.imm;
                break;
            case Op.And:
                v = vals[n.lhs] & vals[n.rhs];
                break;
            case Op.Or:
                v = vals[n.lhs] | vals[n.rhs];
                break;
            case Op.Xor:
                v = vals[n.lhs] ^ vals[n.rhs];
                break;
            case Op.Add:
                v = vals[n.lhs] + vals[n.rhs];
                break;
            case Op.Sub:
                v = vals[n.lhs] - vals[n.rhs];
                break;
            case Op.Shl:
                v = (n.shiftAmt >= 64) ? 0UL : (vals[n.lhs] << n.shiftAmt);
                break;
            case Op.LShr:
                v = (n.shiftAmt >= 64) ? 0UL : (vals[n.lhs] >> n.shiftAmt);
                break;
            case Op.AShr: {
                long sv = cast(long)vals[n.lhs];
                v = (n.shiftAmt >= 64) ? cast(ulong)(sv >> 63) : cast(ulong)(sv >> n.shiftAmt);
                break;
            }
            case Op.Sext8:
                v = cast(ulong)cast(long)cast(byte)(vals[n.lhs] & 0xFFUL);
                break;
            case Op.Sext16:
                v = cast(ulong)cast(long)cast(short)(vals[n.lhs] & 0xFFFFUL);
                break;
            case Op.Sext32:
                v = cast(ulong)cast(long)cast(int)(vals[n.lhs] & 0xFFFFFFFFUL);
                break;
            case Op.Zext16:
                v = vals[n.lhs] & 0xFFFFUL;
                break;
            case Op.Copy:
                v = vals[n.lhs];
                break;
            default:
                v = 0;
                break;
        }
        vals[i] = v;
    }
    return vals[dag.root];
}
