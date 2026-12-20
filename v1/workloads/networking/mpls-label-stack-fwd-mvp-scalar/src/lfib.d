module lfib;

@nogc nothrow:

enum MAX_STACK = 8;
enum LFIB_SIZE = 1024;
enum MAX_ECMP  = 8;
enum ELI_LABEL = 7u;

enum MplsOp : ubyte {
    Drop     = 0,
    Swap     = 1,
    Push     = 2,
    Pop      = 3,
    SwapPush = 4,
}

enum FwdStatus : ubyte {
    Forwarded = 0,
    Delivered = 1,
    TtlExpire = 2,
    NoRoute   = 3,
    StackFull = 4,
}

struct MplsLabel {
    uint raw; // [31:12]=label(20b), [11:9]=TC(3b), [8]=BoS(1b), [7:0]=TTL(8b)
}

pragma(inline, true)
uint labelId(uint raw) { return raw >> 12; }
pragma(inline, true)
ubyte labelTc(uint raw) { return cast(ubyte)((raw >> 9) & 0x7u); }
pragma(inline, true)
bool labelBos(uint raw) { return ((raw >> 8) & 1u) != 0; }
pragma(inline, true)
ubyte labelTtl(uint raw) { return cast(ubyte)(raw & 0xFFu); }
pragma(inline, true)
uint makeShim(uint label, ubyte tc, bool bos, ubyte ttl) {
    return ((label & 0xFFFFFu) << 12) |
           ((cast(uint)(tc & 7u)) << 9) |
           (bos ? (1u << 8) : 0u) |
           cast(uint)ttl;
}

struct MplsPacket {
    uint[MAX_STACK] stack;
    ubyte depth;
    // Inner 5-tuple for ECMP entropy when no RFC 6790 ELI/EL is present
    uint srcIp;
    uint dstIp;
    ushort srcPort;
    ushort dstPort;
    ubyte proto;
    byte dscpDelta;
    uint payloadLen;
}

struct EcmpPath {
    ushort outIf;
    uint outLabel;
    uint nhAddr;
}

struct LfibEntry {
    bool valid;
    MplsOp op;
    ubyte numPaths;
    ubyte pushCount;
    uint[2] pushLabels;
    EcmpPath[MAX_ECMP] paths;
}

struct FwdDecision {
    FwdStatus status;
    ushort outIf;
    uint nhAddr;
    uint ecmpHash;
}

struct LfibTable {
    LfibEntry[LFIB_SIZE] entries;
    ulong fwdPackets;
    ulong deliveredIp;
    ulong drops;
}

void lfibInit(LfibTable* tbl) {
    for (size_t i = 0; i < LFIB_SIZE; ++i) {
        tbl.entries[i].valid = false;
    }
    tbl.fwdPackets = 0;
    tbl.deliveredIp = 0;
    tbl.drops = 0;
}

uint computeEcmpHash(const MplsPacket* pkt) {
    // Check RFC 6790 Entropy Label Indicator (label 7) + following Entropy Label
    for (ubyte i = 0; i + 1 < pkt.depth; ++i) {
        if (labelId(pkt.stack[i]) == ELI_LABEL) {
            uint el = labelId(pkt.stack[i + 1]);
            uint h = el ^ (el >> 7) ^ (cast(uint)labelTc(pkt.stack[0]) * 0x9E3779B1u);
            return h * 0x85EBCA6Bu;
        }
    }
    // Fall back to inner IP 5-tuple hash + signed DSCP bias
    uint h = pkt.srcIp ^ (pkt.dstIp * 0x9E3779B1u);
    h ^= (cast(uint)pkt.srcPort << 16) | cast(uint)pkt.dstPort;
    h ^= cast(uint)pkt.proto * 0xC2B2AE35u;
    int signedBias = cast(int)pkt.dscpDelta; // exercises sign-ext
    h ^= cast(uint)(signedBias * 131);
    h ^= h >> 16;
    h *= 0x7FEB352Du;
    h ^= h >> 15;
    return h;
}

FwdDecision mplsForwardStep(LfibTable* tbl, MplsPacket* pkt) {
    if (pkt.depth == 0) {
        tbl.drops += 1;
        return FwdDecision(FwdStatus.NoRoute, 0, 0, 0);
    }

    uint topRaw = pkt.stack[0];
    uint lbl = labelId(topRaw);
    ubyte tc = labelTc(topRaw);
    bool bos = labelBos(topRaw);
    ubyte ttl = labelTtl(topRaw);

    if (ttl <= 1) {
        tbl.drops += 1;
        return FwdDecision(FwdStatus.TtlExpire, 0, 0, 0);
    }
    ubyte newTtl = cast(ubyte)(ttl - 1);

    if (lbl >= LFIB_SIZE || !tbl.entries[lbl].valid) {
        tbl.drops += 1;
        return FwdDecision(FwdStatus.NoRoute, 0, 0, 0);
    }

    const LfibEntry* ent = &tbl.entries[lbl];
    uint hash = computeEcmpHash(pkt);
    uint pathIdx = (ent.numPaths > 0) ? (hash % ent.numPaths) : 0;
    EcmpPath path = ent.paths[pathIdx];

    final switch (ent.op) {
        case MplsOp.Drop:
            tbl.drops += 1;
            return FwdDecision(FwdStatus.NoRoute, 0, 0, hash);

        case MplsOp.Swap:
            pkt.stack[0] = makeShim(path.outLabel, tc, bos, newTtl);
            tbl.fwdPackets += 1;
            return FwdDecision(FwdStatus.Forwarded, path.outIf, path.nhAddr, hash);

        case MplsOp.Push:
            if (cast(uint)pkt.depth + ent.pushCount > MAX_STACK) {
                tbl.drops += 1;
                return FwdDecision(FwdStatus.StackFull, 0, 0, hash);
            }
            for (int k = cast(int)pkt.depth - 1; k >= 0; --k) {
                pkt.stack[k + ent.pushCount] = pkt.stack[k];
            }
            for (ubyte p = 0; p < ent.pushCount; ++p) {
                uint pushLbl = (p == 0) ? path.outLabel : ent.pushLabels[p];
                pkt.stack[p] = makeShim(pushLbl, tc, false, newTtl);
            }
            pkt.depth = cast(ubyte)(pkt.depth + ent.pushCount);
            tbl.fwdPackets += 1;
            return FwdDecision(FwdStatus.Forwarded, path.outIf, path.nhAddr, hash);

        case MplsOp.Pop:
            for (ubyte k = 0; k + 1 < pkt.depth; ++k) {
                pkt.stack[k] = pkt.stack[k + 1];
            }
            pkt.depth -= 1;
            if (pkt.depth == 0) {
                tbl.deliveredIp += 1;
                return FwdDecision(FwdStatus.Delivered, path.outIf, path.nhAddr, hash);
            }
            // Propagate decremented TTL to exposed label (Uniform TTL model)
            uint exposed = pkt.stack[0];
            ubyte expTtl = labelTtl(exposed);
            ubyte minTtl = (newTtl < expTtl) ? newTtl : expTtl;
            pkt.stack[0] = makeShim(labelId(exposed), labelTc(exposed), labelBos(exposed), minTtl);
            tbl.fwdPackets += 1;
            return FwdDecision(FwdStatus.Forwarded, path.outIf, path.nhAddr, hash);

        case MplsOp.SwapPush:
            if (cast(uint)pkt.depth + 1 > MAX_STACK) {
                tbl.drops += 1;
                return FwdDecision(FwdStatus.StackFull, 0, 0, hash);
            }
            pkt.stack[0] = makeShim(ent.pushLabels[0], tc, bos, newTtl);
            for (int k = cast(int)pkt.depth - 1; k >= 0; --k) {
                pkt.stack[k + 1] = pkt.stack[k];
            }
            pkt.stack[0] = makeShim(path.outLabel, tc, false, newTtl);
            pkt.depth += 1;
            tbl.fwdPackets += 1;
            return FwdDecision(FwdStatus.Forwarded, path.outIf, path.nhAddr, hash);
    }
}
