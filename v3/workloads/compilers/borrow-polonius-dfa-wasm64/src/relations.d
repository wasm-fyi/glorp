module relations;

import types;

extern(C) @nogc nothrow:

/// Indexed Datalog relation workspace supporting bit-parallel joins over
/// (Origin, Loan, Point), (Origin, Origin, Point), and (Path, Point).
struct PoloniusState {
    // CFG adjacency: preds[p] and succs[p] as 64-bit point masks
    ulong[MAX_POINTS] cfgSuccs;
    ulong[MAX_POINTS] cfgPreds;

    // loan_killed_at[p] -> 32-bit loan mask killed at point p
    uint[MAX_POINTS] loanKilledMask;
    // loan_invalidated_at[p] -> 32-bit loan mask invalidated at point p
    uint[MAX_POINTS] loanInvalidatedMask;

    // Base & derived liveness
    uint[MAX_POINTS] varUsedMask;
    uint[MAX_POINTS] varDefinedMask;
    uint[MAX_POINTS] varDroppedMask;
    uint[MAX_POINTS] varLiveOnEntry;
    uint[MAX_POINTS] varDropLiveOnEntry;

    uint[MAX_VARS] useDerefOrigins;
    uint[MAX_VARS] dropDerefOrigins;

    // origin_live_on_entry[p] -> 32-bit origin mask
    uint[MAX_POINTS] originLiveOnEntry;

    // subset[p][o1] -> 32-bit mask of o2 such that subset(o1, o2, p)
    uint[MAX_ORIGINS][MAX_POINTS] subsetRel;

    // origin_contains_loan_on_entry[p][o] -> 32-bit loan mask
    uint[MAX_ORIGINS][MAX_POINTS] originContainsLoan;

    // Path initialization / move sets
    uint[MAX_PATHS] pathDescendants; // bitmask of path + all its child paths
    uint[MAX_POINTS] pathAssignedMask;
    uint[MAX_POINTS] pathMovedMask;
    uint[MAX_POINTS] pathAccessedMask;

    uint[MAX_POINTS] pathMaybeInitOnEntry;
    uint[MAX_POINTS] pathMaybeInitOnExit;
    uint[MAX_POINTS] pathMaybeUninitOnEntry;
    uint[MAX_POINTS] pathMaybeUninitOnExit;

    // Derived errors
    ErrorTuple[MAX_FACTS] borrowErrorList;
    uint numBorrowErrors;
    ErrorTuple[MAX_FACTS] moveErrorList;
    uint numMoveErrors;
}

void resetState(PoloniusState* st) {
    for (uint i = 0; i < MAX_POINTS; i++) {
        st.cfgSuccs[i] = 0UL;
        st.cfgPreds[i] = 0UL;
        st.loanKilledMask[i] = 0U;
        st.loanInvalidatedMask[i] = 0U;
        st.varUsedMask[i] = 0U;
        st.varDefinedMask[i] = 0U;
        st.varDroppedMask[i] = 0U;
        st.varLiveOnEntry[i] = 0U;
        st.varDropLiveOnEntry[i] = 0U;
        st.originLiveOnEntry[i] = 0U;
        st.pathAssignedMask[i] = 0U;
        st.pathMovedMask[i] = 0U;
        st.pathAccessedMask[i] = 0U;
        st.pathMaybeInitOnEntry[i] = 0U;
        st.pathMaybeInitOnExit[i] = 0U;
        st.pathMaybeUninitOnEntry[i] = 0U;
        st.pathMaybeUninitOnExit[i] = 0U;
        for (uint o = 0; o < MAX_ORIGINS; o++) {
            st.subsetRel[i][o] = 0U;
            st.originContainsLoan[i][o] = 0U;
        }
    }
    for (uint v = 0; v < MAX_VARS; v++) {
        st.useDerefOrigins[v] = 0U;
        st.dropDerefOrigins[v] = 0U;
    }
    for (uint p = 0; p < MAX_PATHS; p++) {
        st.pathDescendants[p] = 0U;
    }
    st.numBorrowErrors = 0;
    st.numMoveErrors = 0;
}

/// Multi-value helper returning (popcount, highest_bit) as a struct
struct BitStats {
    uint count;
    uint highest;
}

BitStats summarizeMask(uint mask) {
    uint c = 0;
    uint hi = 0;
    for (uint i = 0; i < 32; i++) {
        if ((mask & (1U << i)) != 0U) {
            c++;
            hi = i;
        }
    }
    return BitStats(c, hi);
}
