module mldv2;

import ipv6;

@nogc nothrow:

enum FilterMode : ubyte {
    INCLUDE = 1,
    EXCLUDE = 2,
}

enum RecordType : ubyte {
    MODE_IS_INCLUDE = 1,
    MODE_IS_EXCLUDE = 2,
    CHANGE_TO_INCLUDE_MODE = 3,
    CHANGE_TO_EXCLUDE_MODE = 4,
    ALLOW_NEW_SOURCES = 5,
    BLOCK_OLD_SOURCES = 6,
}

enum uint MAX_SOURCES_PER_GROUP = 128;
enum uint MAX_GROUPS = 96;
enum uint MALI_DEFAULT = 260; // MLDv2 Multicast Address Listening Interval (ticks)
enum uint LLQT_TICKS = 20;    // Last Listener Query Time

struct GroupState {
    bool active;
    Ipv6Addr groupAddr;
    FilterMode mode;
    uint groupTimer;
    uint srcCount; // In INCLUDE: set A. In EXCLUDE: X (timer > 0) union Y (timer == 0)
    Ipv6Addr[MAX_SOURCES_PER_GROUP] srcs;
    uint[MAX_SOURCES_PER_GROUP] timers;
}

struct MulticastTable {
    GroupState* groups;
    uint groupCap;
    uint activeCount;
    ulong transitions;
    ulong forwardAllows;
    ulong forwardBlocks;
}

private GroupState* findOrAllocGroup(MulticastTable* tbl, const ref Ipv6Addr grp, bool create) {
    int freeIdx = -1;
    for (uint i = 0; i < tbl.groupCap; i++) {
        if (tbl.groups[i].active) {
            if (tbl.groups[i].groupAddr.equals(grp)) {
                return &tbl.groups[i];
            }
        } else if (freeIdx < 0) {
            freeIdx = cast(int)i;
        }
    }
    if (!create || freeIdx < 0) return null;
    GroupState* g = &tbl.groups[freeIdx];
    g.active = true;
    g.groupAddr = grp;
    g.mode = FilterMode.INCLUDE;
    g.groupTimer = 0;
    g.srcCount = 0;
    tbl.activeCount++;
    return g;
}

private void removeExpiredZeroTimers(GroupState* g) {
    uint w = 0;
    for (uint i = 0; i < g.srcCount; i++) {
        if (g.timers[i] > 0) {
            g.srcs[w] = g.srcs[i];
            g.timers[w] = g.timers[i];
            w++;
        }
    }
    g.srcCount = w;
}

private void deleteGroupIfEmptyInclude(MulticastTable* tbl, GroupState* g) {
    if (g.mode == FilterMode.INCLUDE && g.srcCount == 0) {
        g.active = false;
        if (tbl.activeCount > 0) tbl.activeCount--;
    }
}

/// Evaluates an RFC 3810 §7.4 MLDv2 / RFC 3376 IGMPv3 group record.
void applyGroupRecord(
    MulticastTable* tbl,
    const ref Ipv6Addr groupAddr,
    RecordType recType,
    Ipv6Addr* rawSrcs,
    uint rawCount
) {
    uint sc = sortAndDedupSources(rawSrcs, rawCount);
    bool create = (recType == RecordType.MODE_IS_EXCLUDE ||
                   recType == RecordType.CHANGE_TO_EXCLUDE_MODE ||
                   ((recType == RecordType.MODE_IS_INCLUDE ||
                     recType == RecordType.CHANGE_TO_INCLUDE_MODE ||
                     recType == RecordType.ALLOW_NEW_SOURCES) && sc > 0));

    GroupState* g = findOrAllocGroup(tbl, groupAddr, create);
    if (g is null) return;
    tbl.transitions++;

    if (g.mode == FilterMode.INCLUDE) {
        final switch (recType) {
            case RecordType.MODE_IS_INCLUDE:
            case RecordType.ALLOW_NEW_SOURCES:
                // INCLUDE(A) + IS_IN(B) / ALLOW(B) -> INCLUDE(A + B), timers(B) = MALI
                for (uint i = 0; i < sc; i++) {
                    g.srcCount = sortedSetUpsert(
                        g.srcs.ptr, g.timers.ptr, g.srcCount, MAX_SOURCES_PER_GROUP,
                        rawSrcs[i], MALI_DEFAULT
                    );
                }
                break;

            case RecordType.CHANGE_TO_INCLUDE_MODE:
                // INCLUDE(A) + TO_IN(B): set timers(B) = MALI; lower (A - B) timers to LLQT
                for (uint i = 0; i < g.srcCount; i++) {
                    if (sortedSetFind(rawSrcs, sc, g.srcs[i]) < 0) {
                        if (g.timers[i] > LLQT_TICKS) g.timers[i] = LLQT_TICKS;
                    }
                }
                for (uint i = 0; i < sc; i++) {
                    g.srcCount = sortedSetUpsert(
                        g.srcs.ptr, g.timers.ptr, g.srcCount, MAX_SOURCES_PER_GROUP,
                        rawSrcs[i], MALI_DEFAULT
                    );
                }
                break;

            case RecordType.MODE_IS_EXCLUDE:
            case RecordType.CHANGE_TO_EXCLUDE_MODE:
                // INCLUDE(A) + IS_EX(B) / TO_EX(B) -> EXCLUDE(X = A * B, Y = B - A)
                // Group Timer = MALI. Sources in X keep timer (or LLQT for TO_EX), sources in Y get timer=0.
                {
                    Ipv6Addr[MAX_SOURCES_PER_GROUP] newSrcs;
                    uint[MAX_SOURCES_PER_GROUP] newTimers;
                    uint nc = 0;

                    for (uint i = 0; i < sc && nc < MAX_SOURCES_PER_GROUP; i++) {
                        int idxA = sortedSetFind(g.srcs.ptr, g.srcCount, rawSrcs[i]);
                        newSrcs[nc] = rawSrcs[i];
                        if (idxA >= 0) {
                            uint t = g.timers[idxA];
                            if (recType == RecordType.CHANGE_TO_EXCLUDE_MODE && t > LLQT_TICKS) {
                                t = LLQT_TICKS;
                            }
                            newTimers[nc] = t;
                        } else {
                            newTimers[nc] = 0; // In Exclude List Y
                        }
                        nc++;
                    }
                    for (uint i = 0; i < nc; i++) {
                        g.srcs[i] = newSrcs[i];
                        g.timers[i] = newTimers[i];
                    }
                    g.srcCount = nc;
                    g.mode = FilterMode.EXCLUDE;
                    g.groupTimer = MALI_DEFAULT;
                }
                break;

            case RecordType.BLOCK_OLD_SOURCES:
                // INCLUDE(A) + BLOCK(B): lower timers for (A * B) to LLQT
                for (uint i = 0; i < g.srcCount; i++) {
                    if (sortedSetFind(rawSrcs, sc, g.srcs[i]) >= 0) {
                        if (g.timers[i] > LLQT_TICKS) g.timers[i] = LLQT_TICKS;
                    }
                }
                break;
        }
        deleteGroupIfEmptyInclude(tbl, g);
    } else {
        // Current mode is EXCLUDE(X, Y): timer > 0 => X (Requested), timer == 0 => Y (Excluded)
        final switch (recType) {
            case RecordType.MODE_IS_INCLUDE:
            case RecordType.ALLOW_NEW_SOURCES:
                // EXCLUDE(X, Y) + IS_IN(A) / ALLOW(A) -> EXCLUDE(X + A, Y - A)
                for (uint i = 0; i < sc; i++) {
                    g.srcCount = sortedSetUpsert(
                        g.srcs.ptr, g.timers.ptr, g.srcCount, MAX_SOURCES_PER_GROUP,
                        rawSrcs[i], MALI_DEFAULT
                    );
                }
                break;

            case RecordType.CHANGE_TO_INCLUDE_MODE:
                // EXCLUDE(X, Y) + TO_IN(A): set timers(A) = MALI, lower (X - A) to LLQT;
                // Group Timer remains running until expiry or deletion.
                for (uint i = 0; i < g.srcCount; i++) {
                    if (g.timers[i] > 0 && sortedSetFind(rawSrcs, sc, g.srcs[i]) < 0) {
                        if (g.timers[i] > LLQT_TICKS) g.timers[i] = LLQT_TICKS;
                    }
                }
                for (uint i = 0; i < sc; i++) {
                    g.srcCount = sortedSetUpsert(
                        g.srcs.ptr, g.timers.ptr, g.srcCount, MAX_SOURCES_PER_GROUP,
                        rawSrcs[i], MALI_DEFAULT
                    );
                }
                if (g.groupTimer > LLQT_TICKS) g.groupTimer = LLQT_TICKS;
                break;

            case RecordType.MODE_IS_EXCLUDE:
            case RecordType.CHANGE_TO_EXCLUDE_MODE:
                // EXCLUDE(X, Y) + TO_EX(A)/IS_EX(A) -> EXCLUDE(A - Y, Y * A), Group Timer = MALI
                {
                    Ipv6Addr[MAX_SOURCES_PER_GROUP] newSrcs;
                    uint[MAX_SOURCES_PER_GROUP] newTimers;
                    uint nc = 0;
                    for (uint i = 0; i < sc && nc < MAX_SOURCES_PER_GROUP; i++) {
                        int idx = sortedSetFind(g.srcs.ptr, g.srcCount, rawSrcs[i]);
                        newSrcs[nc] = rawSrcs[i];
                        if (idx >= 0) {
                            // Keep 0 if in Y, else keep/cap timer in X
                            uint t = g.timers[idx];
                            if (t > 0 && recType == RecordType.CHANGE_TO_EXCLUDE_MODE && t > LLQT_TICKS) {
                                t = LLQT_TICKS;
                            }
                            newTimers[nc] = t;
                        } else {
                            // New source in (A - X - Y) gets groupTimer (or LLQT)
                            newTimers[nc] = (recType == RecordType.CHANGE_TO_EXCLUDE_MODE) ? LLQT_TICKS : g.groupTimer;
                        }
                        nc++;
                    }
                    for (uint i = 0; i < nc; i++) {
                        g.srcs[i] = newSrcs[i];
                        g.timers[i] = newTimers[i];
                    }
                    g.srcCount = nc;
                    g.groupTimer = MALI_DEFAULT;
                }
                break;

            case RecordType.BLOCK_OLD_SOURCES:
                // EXCLUDE(X, Y) + BLOCK(B): add (B - X - Y) with timer = GroupTimer, lower (A * X) to LLQT
                for (uint i = 0; i < sc; i++) {
                    int idx = sortedSetFind(g.srcs.ptr, g.srcCount, rawSrcs[i]);
                    if (idx >= 0) {
                        if (g.timers[idx] > LLQT_TICKS) g.timers[idx] = LLQT_TICKS;
                    } else {
                        g.srcCount = sortedSetUpsert(
                            g.srcs.ptr, g.timers.ptr, g.srcCount, MAX_SOURCES_PER_GROUP,
                            rawSrcs[i], LLQT_TICKS
                        );
                    }
                }
                break;
        }
    }
}

/// Advances all router group & source timers by `dt` ticks per RFC 3810 §7.2 / §7.3.
void tickRouterTimers(MulticastTable* tbl, uint dt) {
    for (uint gi = 0; gi < tbl.groupCap; gi++) {
        GroupState* g = &tbl.groups[gi];
        if (!g.active) continue;

        for (uint si = 0; si < g.srcCount; si++) {
            if (g.timers[si] > dt) {
                g.timers[si] -= dt;
            } else {
                g.timers[si] = 0;
            }
        }

        if (g.mode == FilterMode.INCLUDE) {
            removeExpiredZeroTimers(g);
            deleteGroupIfEmptyInclude(tbl, g);
        } else {
            if (g.groupTimer > dt) {
                g.groupTimer -= dt;
            } else {
                // Group Timer expired: EXCLUDE(X, Y) -> INCLUDE(X) (drop Y where timer==0)
                g.groupTimer = 0;
                g.mode = FilterMode.INCLUDE;
                removeExpiredZeroTimers(g);
                deleteGroupIfEmptyInclude(tbl, g);
            }
        }
    }
}

/// Checks if multicast packet `(src, grp)` should be forwarded on this router interface.
bool shouldForward(MulticastTable* tbl, const ref Ipv6Addr grp, const ref Ipv6Addr src) {
    GroupState* g = findOrAllocGroup(tbl, grp, false);
    if (g is null) {
        tbl.forwardBlocks++;
        return false;
    }
    int idx = sortedSetFind(g.srcs.ptr, g.srcCount, src);
    bool allow;
    if (g.mode == FilterMode.INCLUDE) {
        allow = (idx >= 0 && g.timers[idx] > 0);
    } else {
        // EXCLUDE: forward unless source is in Exclude List Y (idx >= 0 && timer == 0)
        allow = (idx < 0 || g.timers[idx] > 0);
    }
    if (allow) tbl.forwardAllows++;
    else tbl.forwardBlocks++;
    return allow;
}
