module polonius;

import types;
import relations;

extern(C) @nogc nothrow:

private ulong mix64(ulong h, ulong v) {
    h ^= v;
    h *= 0x100000001b3UL;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccdUL;
    h ^= h >> 33;
    return h;
}

private void ingestInputFacts(const PoloniusInput* inp, PoloniusState* st) {
    for (uint i = 0; i < inp.numCfgEdges; i++) {
        PointId u = inp.cfgEdges[i].from;
        PointId v = inp.cfgEdges[i].to;
        if (u < MAX_POINTS && v < MAX_POINTS) {
            st.cfgSuccs[u] |= (1UL << v);
            st.cfgPreds[v] |= (1UL << u);
        }
    }

    for (uint i = 0; i < inp.numLoanKilled; i++) {
        auto f = inp.loanKilledAt[i];
        st.loanKilledMask[f.point] |= (1U << f.loan);
    }

    for (uint i = 0; i < inp.numLoanInvalidated; i++) {
        auto f = inp.loanInvalidatedAt[i];
        st.loanInvalidatedMask[f.point] |= (1U << f.loan);
    }

    for (uint i = 0; i < inp.numLoanIssued; i++) {
        auto f = inp.loanIssuedAt[i];
        st.originContainsLoan[f.point][f.origin] |= (1U << f.loan);
    }

    for (uint i = 0; i < inp.numSubsetBase; i++) {
        auto f = inp.subsetBase[i];
        st.subsetRel[f.point][f.sub] |= (1U << f.sup);
    }

    for (uint i = 0; i < inp.numVarUsed; i++) {
        auto f = inp.varUsedAt[i];
        st.varUsedMask[f.point] |= (1U << f.var);
    }
    for (uint i = 0; i < inp.numVarDefined; i++) {
        auto f = inp.varDefinedAt[i];
        st.varDefinedMask[f.point] |= (1U << f.var);
    }
    for (uint i = 0; i < inp.numVarDropped; i++) {
        auto f = inp.varDroppedAt[i];
        st.varDroppedMask[f.point] |= (1U << f.var);
    }

    for (uint i = 0; i < inp.numUseDerefs; i++) {
        auto f = inp.useVarDerefsOrigin[i];
        st.useDerefOrigins[f.var] |= (1U << f.origin);
    }
    for (uint i = 0; i < inp.numDropDerefs; i++) {
        auto f = inp.dropVarDerefsOrigin[i];
        st.dropDerefOrigins[f.var] |= (1U << f.origin);
    }

    for (uint p = 0; p < inp.numPoints; p++) {
        st.originLiveOnEntry[p] = inp.seedOriginLive[p] | inp.universalOriginsMask;
    }

    // Build path descendant closure (path_moved / path_assigned propagate to child paths)
    for (uint p = 0; p < inp.numPaths; p++) {
        st.pathDescendants[p] = (1U << p);
    }
    for (uint iter = 0; iter < inp.numPaths; iter++) {
        for (uint p = 0; p < inp.numPaths; p++) {
            ubyte par = inp.pathParent[p];
            if (par != 0xFF && par < inp.numPaths) {
                st.pathDescendants[par] |= st.pathDescendants[p];
            }
        }
    }

    for (uint i = 0; i < inp.numPathAssigned; i++) {
        auto f = inp.pathAssignedAt[i];
        st.pathAssignedMask[f.point] |= st.pathDescendants[f.path];
    }
    for (uint i = 0; i < inp.numPathMoved; i++) {
        auto f = inp.pathMovedAt[i];
        st.pathMovedMask[f.point] |= st.pathDescendants[f.path];
    }
    for (uint i = 0; i < inp.numPathAccessed; i++) {
        auto f = inp.pathAccessedAt[i];
        st.pathAccessedMask[f.point] |= (1U << f.path);
    }
}

/// Phase 1: Forward initialization & move-state dataflow
private void solveInitialization(const PoloniusInput* inp, PoloniusState* st) {
    // Everything starts uninitialized at entryPoint unless assigned
    uint allPathsMask = (inp.numPaths == 32) ? ~0U : ((1U << inp.numPaths) - 1U);
    st.pathMaybeUninitOnEntry[inp.entryPoint] = allPathsMask;

    bool changed = true;
    while (changed) {
        changed = false;
        for (uint p = 0; p < inp.numPoints; p++) {
            // Transfer across point p:
            // exit_init   = (entry_init & ~moved_at[p]) | assigned_at[p]
            // exit_uninit = (entry_uninit & ~assigned_at[p]) | moved_at[p]
            uint exitInit = (st.pathMaybeInitOnEntry[p] & ~st.pathMovedMask[p]) | st.pathAssignedMask[p];
            uint exitUninit = (st.pathMaybeUninitOnEntry[p] & ~st.pathAssignedMask[p]) | st.pathMovedMask[p];
            st.pathMaybeInitOnExit[p] = exitInit;
            st.pathMaybeUninitOnExit[p] = exitUninit;

            ulong succs = st.cfgSuccs[p];
            for (uint q = 0; q < inp.numPoints; q++) {
                if ((succs & (1UL << q)) == 0UL) continue;
                uint oldInit = st.pathMaybeInitOnEntry[q];
                uint oldUninit = st.pathMaybeUninitOnEntry[q];
                st.pathMaybeInitOnEntry[q] |= exitInit;
                st.pathMaybeUninitOnEntry[q] |= exitUninit;
                if (st.pathMaybeInitOnEntry[q] != oldInit || st.pathMaybeUninitOnEntry[q] != oldUninit) {
                    changed = true;
                }
            }
        }
    }

    // Collect move errors: accessed path (or moved path) that may be uninitialized on entry
    for (uint p = 0; p < inp.numPoints; p++) {
        uint bad = (st.pathAccessedMask[p] | st.pathMovedMask[p]) & st.pathMaybeUninitOnEntry[p];
        if (bad != 0U) {
            for (uint path = 0; path < inp.numPaths; path++) {
                if ((bad & (1U << path)) != 0U && st.numMoveErrors < MAX_FACTS) {
                    st.moveErrorList[st.numMoveErrors++] = ErrorTuple(cast(ushort)path, cast(ushort)p);
                }
            }
        }
    }
}

/// Phase 2: Backward variable liveness -> origin_live_on_entry
private void solveOriginLiveness(const PoloniusInput* inp, PoloniusState* st) {
    bool changed = true;
    while (changed) {
        changed = false;
        for (int idx = cast(int)inp.numPoints - 1; idx >= 0; idx--) {
            uint p = cast(uint)idx;
            uint liveExit = 0U;
            uint dropLiveExit = 0U;
            ulong succs = st.cfgSuccs[p];
            for (uint q = 0; q < inp.numPoints; q++) {
                if ((succs & (1UL << q)) != 0UL) {
                    liveExit |= st.varLiveOnEntry[q];
                    dropLiveExit |= st.varDropLiveOnEntry[q];
                }
            }

            uint liveEntry = st.varUsedMask[p] | (liveExit & ~st.varDefinedMask[p]);
            uint dropEntry = st.varDroppedMask[p] | (dropLiveExit & ~st.varDefinedMask[p]);
            if (liveEntry != st.varLiveOnEntry[p] || dropEntry != st.varDropLiveOnEntry[p]) {
                st.varLiveOnEntry[p] = liveEntry;
                st.varDropLiveOnEntry[p] = dropEntry;
                changed = true;
            }
        }
    }

    for (uint p = 0; p < inp.numPoints; p++) {
        uint vLive = st.varLiveOnEntry[p];
        uint vDrop = st.varDropLiveOnEntry[p];
        uint oMask = st.originLiveOnEntry[p];
        for (uint v = 0; v < inp.numVars; v++) {
            if ((vLive & (1U << v)) != 0U) {
                oMask |= st.useDerefOrigins[v];
            }
            if ((vDrop & (1U << v)) != 0U) {
                oMask |= st.dropDerefOrigins[v];
            }
        }
        st.originLiveOnEntry[p] = oMask;
    }
}

/// Phase 3: Polonius Datalog fixpoint over subset + origin_contains_loan_on_entry
private uint solveBorrowLoans(const PoloniusInput* inp, PoloniusState* st) {
    uint derivedEdges = 0;
    bool changed = true;
    while (changed) {
        changed = false;
        for (uint p = 0; p < inp.numPoints; p++) {
            // 1. Transitive subset propagation at point p:
            // origin_contains_loan(o2, L, p) :- origin_contains_loan(o1, L, p), subset(o1, o2, p)
            bool localChanged = true;
            while (localChanged) {
                localChanged = false;
                for (uint o1 = 0; o1 < inp.numOrigins; o1++) {
                    uint loans = st.originContainsLoan[p][o1];
                    if (loans == 0U) continue;
                    uint sups = st.subsetRel[p][o1];
                    if (sups == 0U) continue;
                    for (uint o2 = 0; o2 < inp.numOrigins; o2++) {
                        if ((sups & (1U << o2)) != 0U) {
                            uint before = st.originContainsLoan[p][o2];
                            uint after = before | loans;
                            if (after != before) {
                                st.originContainsLoan[p][o2] = after;
                                localChanged = true;
                                changed = true;
                                derivedEdges++;
                            }
                        }
                    }
                }
            }

            // 2. Propagate live loans across cfg_edge(p, q) unless killed at p
            uint killed = st.loanKilledMask[p];
            ulong succs = st.cfgSuccs[p];
            for (uint q = 0; q < inp.numPoints; q++) {
                if ((succs & (1UL << q)) == 0UL) continue;
                uint liveAtQ = st.originLiveOnEntry[q];
                for (uint o = 0; o < inp.numOrigins; o++) {
                    if ((liveAtQ & (1U << o)) == 0U) continue;
                    uint propLoans = st.originContainsLoan[p][o] & ~killed;
                    if (propLoans == 0U) continue;
                    uint before = st.originContainsLoan[q][o];
                    uint after = before | propLoans;
                    if (after != before) {
                        st.originContainsLoan[q][o] = after;
                        changed = true;
                        derivedEdges++;
                    }
                }
            }
        }
    }

    // Derive borrow errors:
    // errors(L, P) :- loan_invalidated_at(L, P), origin_contains_loan_on_entry(O, L, P), origin_live_on_entry(O, P)
    for (uint p = 0; p < inp.numPoints; p++) {
        uint inv = st.loanInvalidatedMask[p];
        if (inv == 0U) continue;
        uint live = st.originLiveOnEntry[p];
        uint activeLoansAtP = 0U;
        for (uint o = 0; o < inp.numOrigins; o++) {
            if ((live & (1U << o)) != 0U) {
                activeLoansAtP |= st.originContainsLoan[p][o];
            }
        }
        uint errLoans = inv & activeLoansAtP;
        if (errLoans != 0U) {
            for (uint l = 0; l < inp.numLoans; l++) {
                if ((errLoans & (1U << l)) != 0U && st.numBorrowErrors < MAX_FACTS) {
                    st.borrowErrorList[st.numBorrowErrors++] = ErrorTuple(cast(ushort)l, cast(ushort)p);
                }
            }
        }
    }

    return derivedEdges;
}

SolveResult runPolonius(const PoloniusInput* inp, PoloniusState* st) {
    resetState(st);
    ingestInputFacts(inp, st);
    solveInitialization(inp, st);
    solveOriginLiveness(inp, st);
    uint derived = solveBorrowLoans(inp, st);

    ulong digest = 0xcbf29ce484222325UL;
    for (uint i = 0; i < st.numBorrowErrors; i++) {
        digest = mix64(digest, (cast(ulong)st.borrowErrorList[i].id << 16) | st.borrowErrorList[i].point);
    }
    for (uint i = 0; i < st.numMoveErrors; i++) {
        digest = mix64(digest, (1UL << 32) | (cast(ulong)st.moveErrorList[i].id << 16) | st.moveErrorList[i].point);
    }
    for (uint p = 0; p < inp.numPoints; p++) {
        BitStats bs = summarizeMask(st.originLiveOnEntry[p]);
        digest = mix64(digest, (cast(ulong)bs.count << 8) | bs.highest);
        digest = mix64(digest, st.pathMaybeInitOnEntry[p]);
    }

    return SolveResult(st.numBorrowErrors, st.numMoveErrors, derived, digest);
}
