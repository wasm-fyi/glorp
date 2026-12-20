module main;

import ipv6;
import mldv2;

@nogc nothrow:

extern (C) {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    ulong XXH64(const(void)* input, size_t length, ulong seed);
}

export extern (C) ulong benchmark() {
    glorp_heap_reset();

    auto groups = cast(GroupState*)glorp_malloc(GroupState.sizeof * MAX_GROUPS);
    if (groups is null) return 0;

    MulticastTable tbl;
    tbl.groups = groups;
    tbl.groupCap = MAX_GROUPS;
    tbl.activeCount = 0;
    tbl.transitions = 0;
    tbl.forwardAllows = 0;
    tbl.forwardBlocks = 0;

    for (uint i = 0; i < MAX_GROUPS; i++) {
        tbl.groups[i].active = false;
    }

    Ipv6Addr[64] srcScratch;
    ulong rng = 0x3810_3376_4D4C_4476UL;

    // 480 MLDv2 / IGMPv3 group report events exercising all 6 RFC 3810 record types
    for (uint step = 0; step < 480; step++) {
        rng = rng * 6364136223846793005UL + 1442695040888963407UL;
        uint grpId = cast(uint)((rng >> 16) % 72);
        Ipv6Addr grp = makeSsmGroup(0x100 + (grpId & 3), grpId + 1);

        RecordType rtype;
        final switch (step % 6) {
            case 0: rtype = RecordType.MODE_IS_INCLUDE; break;
            case 1: rtype = RecordType.ALLOW_NEW_SOURCES; break;
            case 2: rtype = RecordType.CHANGE_TO_EXCLUDE_MODE; break;
            case 3: rtype = RecordType.MODE_IS_EXCLUDE; break;
            case 4: rtype = RecordType.BLOCK_OLD_SOURCES; break;
            case 5: rtype = RecordType.CHANGE_TO_INCLUDE_MODE; break;
        }

        uint nSrc = (step % 13 == 12) ? 0 : (4 + (step % 17));
        for (uint k = 0; k < nSrc; k++) {
            rng = rng * 6364136223846793005UL + 1442695040888963407UL;
            uint hostId = cast(uint)((rng >> 24) % 96) + 1;
            uint asn = 64512 + ((grpId + hostId) & 7);
            srcScratch[k] = makeSourceAddr(asn, hostId);
        }

        applyGroupRecord(&tbl, grp, rtype, srcScratch.ptr, nSrc);

        // Every 10 reports, advance router timers and probe (S, G) forwarding decisions
        if ((step % 10) == 9) {
            tickRouterTimers(&tbl, 15);
            for (uint q = 0; q < 40; q++) {
                uint qg = (step + q * 7) % 72;
                uint qh = ((step * 3 + q * 11) % 96) + 1;
                Ipv6Addr qGrp = makeSsmGroup(0x100 + (qg & 3), qg + 1);
                Ipv6Addr qSrc = makeSourceAddr(64512 + ((qg + qh) & 7), qh);
                shouldForward(&tbl, qGrp, qSrc);
            }
        }
    }

    // Final aging sweep
    tickRouterTimers(&tbl, 120);

    ulong digest = 14695981039346656037UL;
    for (uint i = 0; i < MAX_GROUPS; i++) {
        if (tbl.groups[i].active) {
            ulong h = XXH64(
                tbl.groups[i].srcs.ptr,
                Ipv6Addr.sizeof * tbl.groups[i].srcCount,
                tbl.groups[i].groupAddr.hi ^ tbl.groups[i].groupAddr.lo
            );
            digest ^= h ^ (cast(ulong)tbl.groups[i].mode << 56) ^ tbl.groups[i].groupTimer;
            digest *= 1099511628211UL;
        }
    }

    digest ^= (tbl.activeCount * 0x9E3779B97F4A7C15UL)
            ^ (tbl.transitions << 12)
            ^ (tbl.forwardAllows * 0xBF58476D1CE4E5B9UL)
            ^ (tbl.forwardBlocks * 0x94D049BB133111EBUL);
    return digest;
}
