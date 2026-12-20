module analysis;

import hierarchy;

extern(C) @nogc nothrow:

struct DevirtStats {
    uint totalVirtualSites;
    uint chaMonomorphic;
    uint rtaMonomorphic;
    uint rtaPic2;
    uint rtaStillVirtual;
    uint liveMethodsCha;
    uint liveMethodsRta;
    ulong instantiatedMask;
}

private void collectUniqueTargets(
    const Program* p,
    ulong classMask,
    short slotId,
    short* outTargets,
    ref uint outCount
) {
    outCount = 0;
    for (uint c = 0; c < p.numClasses; c++) {
        if ((classMask & (1UL << c)) == 0UL) continue;
        if (p.classes[c].isAbstract) continue;
        short target = p.classes[c].vtable[slotId];
        if (target < 0) continue;
        bool dup = false;
        for (uint k = 0; k < outCount; k++) {
            if (outTargets[k] == target) {
                dup = true;
                break;
            }
        }
        if (!dup && outCount < 16) {
            outTargets[outCount++] = target;
        }
    }
}

/// Pure Class Hierarchy Analysis (CHA): counts reachable methods & monomorphic sites
/// using full concreteSubtypeMask without instantiation filtering.
void runCHA(const Program* p, DevirtStats* stats) {
    ulong[2] visited;
    visited[0] = 0UL;
    visited[1] = 0UL;
    short[MAX_METHODS] queue;
    uint qHead = 0;
    uint qTail = 0;

    void enqueue(short mId) {
        if (mId < 0 || mId >= cast(short)p.numMethods) return;
        uint word = cast(uint)mId >> 6;
        uint bit = cast(uint)mId & 63U;
        if ((visited[word] & (1UL << bit)) == 0UL) {
            visited[word] |= (1UL << bit);
            queue[qTail++] = mId;
        }
    }

    enqueue(p.entryMethod);
    short[16] targets;

    while (qHead < qTail) {
        short mId = queue[qHead++];
        const MethodDef* m = &p.methods[mId];
        for (uint i = 0; i < m.numInsts; i++) {
            auto inst = m.insts[i];
            if (inst.kind == CallKind.CallDirect) {
                enqueue(inst.arg0);
            } else if (inst.kind == CallKind.CallVirtual) {
                stats.totalVirtualSites++;
                int staticCls = cast(int)inst.arg0;
                short slot = inst.arg1;
                ulong cone = p.classes[staticCls].concreteSubtypeMask;
                uint nTgt = 0;
                collectUniqueTargets(p, cone, slot, targets.ptr, nTgt);
                if (nTgt == 1) {
                    stats.chaMonomorphic++;
                }
                for (uint k = 0; k < nTgt; k++) {
                    enqueue(targets[k]);
                }
            }
        }
    }

    stats.liveMethodsCha = qTail;
}

/// Rapid Type Analysis (RTA) + Call-Site Devirtualization Rewriter:
/// Iteratively discovers live-instantiated classes and narrows virtual dispatch cones.
void runRTAAndDevirtualize(Program* p, DevirtStats* stats) {
    ulong[2] liveMethodMask;
    liveMethodMask[0] = 0UL;
    liveMethodMask[1] = 0UL;

    short[MAX_METHODS] methodQueue;
    uint qHead = 0;
    uint qTail = 0;

    ulong instantiated = 0UL;

    void markLiveMethod(short mId) {
        if (mId < 0 || mId >= cast(short)p.numMethods) return;
        uint word = cast(uint)mId >> 6;
        uint bit = cast(uint)mId & 63U;
        if ((liveMethodMask[word] & (1UL << bit)) == 0UL) {
            liveMethodMask[word] |= (1UL << bit);
            methodQueue[qTail++] = mId;
        }
    }

    markLiveMethod(p.entryMethod);

    // Fixpoint over newly discovered methods & newly instantiated classes
    short[16] targets;
    bool changed = true;
    while (changed) {
        changed = false;

        // 1. Drain newly queued live methods
        while (qHead < qTail) {
            short mId = methodQueue[qHead++];
            const MethodDef* m = &p.methods[mId];
            for (uint i = 0; i < m.numInsts; i++) {
                auto inst = m.insts[i];
                if (inst.kind == CallKind.Alloc) {
                    int cls = cast(int)inst.arg0;
                    if (cls >= 0 && cls < cast(int)p.numClasses) {
                        ulong bit = 1UL << cls;
                        if ((instantiated & bit) == 0UL) {
                            instantiated |= bit;
                            changed = true;
                        }
                    }
                } else if (inst.kind == CallKind.CallDirect) {
                    uint prevTail = qTail;
                    markLiveMethod(inst.arg0);
                    if (qTail != prevTail) changed = true;
                }
            }
        }

        // 2. Re-evaluate all virtual call sites in live methods against current instantiated bitset
        for (uint mIdx = 0; mIdx < qTail; mIdx++) {
            short mId = methodQueue[mIdx];
            const MethodDef* m = &p.methods[mId];
            for (uint i = 0; i < m.numInsts; i++) {
                auto inst = m.insts[i];
                if (inst.kind == CallKind.CallVirtual) {
                    int staticCls = cast(int)inst.arg0;
                    short slot = inst.arg1;
                    ulong cone = p.classes[staticCls].concreteSubtypeMask & instantiated;
                    uint nTgt = 0;
                    collectUniqueTargets(p, cone, slot, targets.ptr, nTgt);
                    for (uint k = 0; k < nTgt; k++) {
                        uint prevTail = qTail;
                        markLiveMethod(targets[k]);
                        if (qTail != prevTail) changed = true;
                    }
                }
            }
        }
    }

    stats.liveMethodsRta = qTail;
    stats.instantiatedMask = instantiated;

    // Rewrite virtual call sites in live methods using RTA narrowed targets
    for (uint mIdx = 0; mIdx < qTail; mIdx++) {
        short mId = methodQueue[mIdx];
        MethodDef* m = &p.methods[mId];
        for (uint i = 0; i < m.numInsts; i++) {
            IRInst* inst = &m.insts[i];
            if (inst.kind == CallKind.CallVirtual) {
                int staticCls = cast(int)inst.arg0;
                short slot = inst.arg1;
                ulong cone = p.classes[staticCls].concreteSubtypeMask & instantiated;
                uint nTgt = 0;
                collectUniqueTargets(p, cone, slot, targets.ptr, nTgt);
                if (nTgt == 1) {
                    inst.kind = CallKind.CallDirect;
                    inst.arg0 = targets[0];
                    inst.arg1 = -1;
                    stats.rtaMonomorphic++;
                } else if (nTgt == 2) {
                    inst.kind = CallKind.CallPic2;
                    inst.arg0 = targets[0];
                    inst.arg1 = targets[1];
                    stats.rtaPic2++;
                } else {
                    stats.rtaStillVirtual++;
                }
            }
        }
    }
}

/// Deterministic call-trace simulator verifying exact dispatch equivalence pre/post devirtualization
ulong simulateDispatchTrace(const Program* p) {
    ulong h = 0xcbf29ce484222325UL;
    short[8] recvClass;
    for (uint i = 0; i < 8; i++) recvClass[i] = -1;

    void execMethod(short mId, uint depth) {
        if (depth > 6 || mId < 0 || mId >= cast(short)p.numMethods) return;
        const MethodDef* m = &p.methods[mId];
        h ^= cast(ulong)mId;
        h *= 0x100000001b3UL;

        for (uint i = 0; i < m.numInsts; i++) {
            auto inst = m.insts[i];
            if (inst.kind == CallKind.Alloc) {
                if (inst.receiverVar >= 0 && inst.receiverVar < 8) {
                    recvClass[inst.receiverVar] = inst.arg0;
                }
            } else if (inst.kind == CallKind.CallDirect) {
                execMethod(inst.arg0, depth + 1);
            } else if (inst.kind == CallKind.CallVirtual) {
                short rc = (inst.receiverVar >= 0 && inst.receiverVar < 8) ? recvClass[inst.receiverVar] : inst.arg0;
                if (rc < 0) rc = inst.arg0;
                short target = p.classes[rc].vtable[inst.arg1];
                execMethod(target, depth + 1);
            } else if (inst.kind == CallKind.CallPic2) {
                // Guard checks receiver's dynamic class vtable slot against PIC targets
                short rc = (inst.receiverVar >= 0 && inst.receiverVar < 8) ? recvClass[inst.receiverVar] : 0;
                short t0 = inst.arg0;
                short t1 = inst.arg1;
                short resolved = (rc >= 0 && p.methods[t0].slotId >= 0) ? p.classes[rc].vtable[p.methods[t0].slotId] : t0;
                if (resolved == t0) execMethod(t0, depth + 1);
                else execMethod(t1, depth + 1);
            }
        }
    }

    execMethod(p.entryMethod, 0);
    return h;
}
