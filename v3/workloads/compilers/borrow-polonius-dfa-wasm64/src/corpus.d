module corpus;

import types;

extern(C) @nogc nothrow:

/// 0: Polonius Problem Case #3 (`get_default` returning `&mut V` from match).
/// Must produce 0 borrow errors and 0 move errors!
void buildProblemCase3(PoloniusInput* inp) {
    clearInput(inp);
    inp.numPoints = 8;
    inp.numOrigins = 4; // O0 = 'map (universal), O1 = 'tmp, O2 = 'ret (universal), O3 = 'new_tmp
    inp.numLoans = 3;   // L0 = map.get_mut(), L1 = map.insert(), L2 = second get_mut()
    inp.numVars = 3;    // V0 = map, V1 = v, V2 = ret
    inp.numPaths = 3;
    inp.entryPoint = 0;
    inp.universalOriginsMask = (1U << 0); // O0 universal; O2 only live on return paths!

    // CFG:
    // 0 (entry) -> 1 (get_mut -> L0) -> 2 (branch)
    // 2 -> 3 (Some arm: return v) -> 7 (exit)
    // 2 -> 4 (None arm: drop v, map.insert -> L1) -> 5 (get_mut -> L2) -> 6 (return) -> 7 (exit)
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(0, 1);
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(1, 2);
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(2, 3);
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(2, 4);
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(3, 7);
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(4, 5);
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(5, 6);
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(6, 7);

    // Init V0 (map) at 0
    inp.pathAssignedAt[inp.numPathAssigned++] = PathPointFact(0, 0);

    // At point 1: L0 issued to O1, subset(O1, O2, 1), V1 defined
    inp.loanIssuedAt[inp.numLoanIssued++] = LoanIssuedFact(1, 0, 1);
    inp.subsetBase[inp.numSubsetBase++] = SubsetFact(1, 2, 1);
    inp.varDefinedAt[inp.numVarDefined++] = VarPointFact(1, 1);

    // At point 3 (Some): V1 used (derefs O1), V2 defined (derefs O2)
    inp.varUsedAt[inp.numVarUsed++] = VarPointFact(1, 3);
    inp.seedOriginLive[3] = (1U << 2);

    // At point 4 (None): map.insert mutates map -> invalidates L0, issues L1
    // Note: O1 and O2 are NOT live on entry to point 4!
    inp.loanInvalidatedAt[inp.numLoanInvalidated++] = LoanPointFact(0, 4);
    inp.loanIssuedAt[inp.numLoanIssued++] = LoanIssuedFact(3, 1, 4);

    // At point 5: second get_mut -> L2 into O3, subset(O3, O2, 5)
    inp.loanIssuedAt[inp.numLoanIssued++] = LoanIssuedFact(3, 2, 5);
    inp.subsetBase[inp.numSubsetBase++] = SubsetFact(3, 2, 5);
    inp.seedOriginLive[6] = (1U << 2);

    inp.useVarDerefsOrigin[inp.numUseDerefs++] = VarOriginFact(1, 1);
    inp.useVarDerefsOrigin[inp.numUseDerefs++] = VarOriginFact(2, 2);
}

/// 1: Aliasing violation across branch: L0 still live at P4 when map is mutated!
/// Must detect borrowError(L0, P4).
void buildAliasingViolation(PoloniusInput* inp) {
    buildProblemCase3(inp);
    // Now point 6 also uses V1 (keeping O1 live through point 4 and 5!)
    inp.varUsedAt[inp.numVarUsed++] = VarPointFact(1, 6);
}

/// 2: Loop reborrow with kill-on-reassignment: `p = &mut (*p).next` inside loop.
/// Loan L0 is killed at point 3 before looping back to point 1 -> 0 errors!
void buildLoopReborrowWithKill(PoloniusInput* inp) {
    clearInput(inp);
    inp.numPoints = 6;
    inp.numOrigins = 3;
    inp.numLoans = 2;
    inp.numVars = 2;
    inp.numPaths = 2;
    inp.entryPoint = 0;

    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(0, 1);
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(1, 2);
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(2, 3);
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(3, 4);
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(4, 1); // loop back-edge
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(4, 5);

    inp.pathAssignedAt[inp.numPathAssigned++] = PathPointFact(0, 0);
    inp.pathAssignedAt[inp.numPathAssigned++] = PathPointFact(1, 0);

    // Point 1: borrow into O0 (L0)
    inp.loanIssuedAt[inp.numLoanIssued++] = LoanIssuedFact(0, 0, 1);
    inp.varDefinedAt[inp.numVarDefined++] = VarPointFact(0, 1);
    inp.useVarDerefsOrigin[inp.numUseDerefs++] = VarOriginFact(0, 0);

    // Point 2: use p (V0)
    inp.varUsedAt[inp.numVarUsed++] = VarPointFact(0, 2);

    // Point 3: reassign p -> kills L0, issues L1 into O1, subset(O1 -> O0)
    inp.loanKilledAt[inp.numLoanKilled++] = LoanPointFact(0, 3);
    inp.loanInvalidatedAt[inp.numLoanInvalidated++] = LoanPointFact(0, 4); // invalidated after kill!
    inp.loanIssuedAt[inp.numLoanIssued++] = LoanIssuedFact(1, 1, 3);
    inp.subsetBase[inp.numSubsetBase++] = SubsetFact(1, 0, 3);

    // Point 5: use p
    inp.varUsedAt[inp.numVarUsed++] = VarPointFact(0, 5);
}

/// 3: Partial struct move across diamond CFG:
/// Path 0 = pair, Path 1 = pair.0, Path 2 = pair.1
/// Left branch moves pair.0; Right branch reads pair.1.
/// Join accesses pair.0 -> MUST detect moveError(path 1, join)!
void buildPartialStructMove(PoloniusInput* inp, bool reinitLeft) {
    clearInput(inp);
    inp.numPoints = 6;
    inp.numOrigins = 2;
    inp.numLoans = 1;
    inp.numVars = 1;
    inp.numPaths = 3;
    inp.entryPoint = 0;

    inp.pathParent[1] = 0;
    inp.pathParent[2] = 0;

    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(0, 1);
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(1, 2); // left arm
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(1, 3); // right arm
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(2, 4);
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(3, 4);
    inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(4, 5);

    // Point 0: initialize whole pair (0 -> propagates to 1 and 2)
    inp.pathAssignedAt[inp.numPathAssigned++] = PathPointFact(0, 0);
    // Point 2 (left arm): move pair.0
    inp.pathMovedAt[inp.numPathMoved++] = PathPointFact(1, 2);
    if (reinitLeft) {
        // Point 2 -> 4 reinitializes pair.0? Put reinit at point 3? No, at point 2 after move -> wait:
        // Move happens on entry/exit of 2; let's reinit at 4? No, access is at 5, so reinit at 4 fixes it!
        inp.pathAssignedAt[inp.numPathAssigned++] = PathPointFact(1, 4);
    }
    // Point 3 (right arm): access pair.1 (always initialized -> valid!)
    inp.pathAccessedAt[inp.numPathAccessed++] = PathPointFact(2, 3);
    // Point 5 (after join): access pair.0 (invalid if not reinitialized!)
    inp.pathAccessedAt[inp.numPathAccessed++] = PathPointFact(1, 5);
}

/// 4..9: Procedural deep CFG borrow & move graphs (up to 48 points, 20 origins, 20 loans)
void buildProceduralGraph(PoloniusInput* inp, uint seed) {
    clearInput(inp);
    uint nPts = 36 + (seed % 13);
    uint nOrg = 16 + (seed % 7);
    uint nLoans = 16 + (seed % 7);
    uint nVars = 12;
    uint nPaths = 12;

    inp.numPoints = nPts;
    inp.numOrigins = nOrg;
    inp.numLoans = nLoans;
    inp.numVars = nVars;
    inp.numPaths = nPaths;
    inp.entryPoint = 0;
    inp.universalOriginsMask = 1U;

    // Path tree: 0..3 roots, 4..11 children
    for (uint p = 4; p < nPaths; p++) {
        inp.pathParent[p] = cast(ubyte)(p % 4);
    }

    uint rng = seed * 0x9E3779B9U + 0x13579BDFU;
    uint nextRng() {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return rng;
    }

    // Backbone + diamond branches + loop backedges
    for (uint p = 0; p + 1 < nPts; p++) {
        inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(cast(ushort)p, cast(ushort)(p + 1));
        if ((p % 5 == 1) && p + 3 < nPts && inp.numCfgEdges < MAX_EDGES) {
            inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(cast(ushort)p, cast(ushort)(p + 3));
        }
        if ((p % 9 == 7) && p >= 4 && inp.numCfgEdges < MAX_EDGES) {
            inp.cfgEdges[inp.numCfgEdges++] = CfgEdge(cast(ushort)p, cast(ushort)(p - 3));
        }
    }

    // Initialize root paths at entry
    for (uint p = 0; p < 4; p++) {
        inp.pathAssignedAt[inp.numPathAssigned++] = PathPointFact(cast(ushort)p, 0);
    }

    // Wire var -> origin deref relations
    for (uint v = 0; v < nVars; v++) {
        inp.useVarDerefsOrigin[inp.numUseDerefs++] = VarOriginFact(cast(ushort)v, cast(ushort)(v % nOrg));
        if ((v & 1) == 0) {
            inp.dropVarDerefsOrigin[inp.numDropDerefs++] = VarOriginFact(cast(ushort)v, cast(ushort)((v + 3) % nOrg));
        }
    }

    // Populate loans, subsets, kills, invalidations, var uses/defs, moves
    for (uint step = 0; step < 36; step++) {
        uint pt = 1 + (nextRng() % (nPts - 2));
        uint o1 = 1 + (nextRng() % (nOrg - 1));
        uint o2 = (o1 + 1 + (nextRng() % 3)) % nOrg;
        uint loan = nextRng() % nLoans;
        uint var = nextRng() % nVars;

        if (inp.numLoanIssued < MAX_FACTS) {
            inp.loanIssuedAt[inp.numLoanIssued++] = LoanIssuedFact(cast(ushort)o1, cast(ushort)loan, cast(ushort)pt);
        }
        if (inp.numSubsetBase < MAX_FACTS) {
            inp.subsetBase[inp.numSubsetBase++] = SubsetFact(cast(ushort)o1, cast(ushort)o2, cast(ushort)pt);
        }
        if ((step % 3 == 0) && inp.numLoanKilled < MAX_FACTS) {
            uint kpt = (pt + 2 < nPts) ? pt + 2 : pt;
            inp.loanKilledAt[inp.numLoanKilled++] = LoanPointFact(cast(ushort)loan, cast(ushort)kpt);
        }
        if ((step % 4 == 0) && inp.numLoanInvalidated < MAX_FACTS) {
            uint ipt = (pt + 3 < nPts) ? pt + 3 : pt;
            inp.loanInvalidatedAt[inp.numLoanInvalidated++] = LoanPointFact(cast(ushort)loan, cast(ushort)ipt);
        }
        if (inp.numVarDefined < MAX_FACTS) {
            inp.varDefinedAt[inp.numVarDefined++] = VarPointFact(cast(ushort)var, cast(ushort)pt);
        }
        if (inp.numVarUsed < MAX_FACTS) {
            uint upt = (pt + 4 < nPts) ? pt + 4 : nPts - 1;
            inp.varUsedAt[inp.numVarUsed++] = VarPointFact(cast(ushort)var, cast(ushort)upt);
        }
        if ((step % 5 == 0) && inp.numPathMoved < MAX_FACTS) {
            uint path = 4 + (nextRng() % (nPaths - 4));
            inp.pathMovedAt[inp.numPathMoved++] = PathPointFact(cast(ushort)path, cast(ushort)pt);
            if (inp.numPathAccessed < MAX_FACTS) {
                uint apt = (pt + 2 < nPts) ? pt + 2 : nPts - 1;
                inp.pathAccessedAt[inp.numPathAccessed++] = PathPointFact(cast(ushort)path, cast(ushort)apt);
            }
        }
    }
}
