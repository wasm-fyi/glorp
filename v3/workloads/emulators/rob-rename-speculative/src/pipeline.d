module pipeline;

import isa;
import predictor;
import prf_rob;

@nogc nothrow:

struct CoreStats {
    ulong cycles;
    ulong commits;
    ulong flushes;
    ulong mispredicts;
    ulong specBranches;
    ulong prfReclaims;
    ulong stlForwards;
    ulong btbHits;
    ulong rasHits;
}

pragma(inline, true)
bool addrRangesOverlap(ulong aAddr, ubyte aSize, ulong bAddr, ubyte bSize) {
    if (aAddr + aSize <= GUEST_MEM_SIZE && bAddr + bSize <= GUEST_MEM_SIZE) {
        return (aAddr < bAddr + bSize) && (bAddr < aAddr + aSize);
    }
    for (uint i = 0; i < aSize; i++) {
        ulong aa = (aAddr + i) & GUEST_MEM_MASK;
        for (uint j = 0; j < bSize; j++) {
            if (aa == ((bAddr + j) & GUEST_MEM_MASK)) return true;
        }
    }
    return false;
}

struct OooCore {
@nogc nothrow:
    PrfFile prf;
    BranchPredictor pred;
    ubyte[GUEST_MEM_SIZE] mem;

    DecodeEntry[DECODE_BUF_SIZE] decodeBuf;
    uint decHead, decTail, decCount;

    RobEntry[ROB_SIZE] rob;
    uint robHead, robTail, robCount;

    BobEntry[BOB_SIZE] bob;
    uint bobHead, bobTail, bobCount;

    IqEntry[IQ_SIZE] iq;

    LoadQueueEntry[LQ_SIZE] lq;
    uint lqHead, lqTail, lqCount;

    StoreQueueEntry[SQ_SIZE] sq;
    uint sqHead, sqTail, sqCount;

    ExecSlot[NUM_ALU_PIPES] aluPipes;
    ExecSlot[NUM_MEM_PIPES] memPipes;

    uint fetchPc;
    ulong nextSeqNum;
    bool fetchHalted;
    bool coreHalted;
    bool timedOut;
    CoreStats stats;

    void reset(const(ubyte)* initMem) {
        prf.reset();
        pred.reset();
        memcpy(mem.ptr, initMem, GUEST_MEM_SIZE);

        memset(decodeBuf.ptr, 0, decodeBuf.sizeof);
        decHead = 0;
        decTail = 0;
        decCount = 0;

        memset(rob.ptr, 0, rob.sizeof);
        robHead = 0;
        robTail = 0;
        robCount = 0;

        memset(bob.ptr, 0, bob.sizeof);
        bobHead = 0;
        bobTail = 0;
        bobCount = 0;

        memset(iq.ptr, 0, iq.sizeof);

        memset(lq.ptr, 0, lq.sizeof);
        lqHead = 0;
        lqTail = 0;
        lqCount = 0;

        memset(sq.ptr, 0, sq.sizeof);
        sqHead = 0;
        sqTail = 0;
        sqCount = 0;

        memset(aluPipes.ptr, 0, aluPipes.sizeof);
        memset(memPipes.ptr, 0, memPipes.sizeof);

        fetchPc = 0;
        nextSeqNum = 1;
        fetchHalted = false;
        coreHalted = false;
        timedOut = false;
        memset(&stats, 0, stats.sizeof);
    }

    void stageCommit() {
        for (uint c = 0; c < FETCH_WIDTH; c++) {
            if (robCount == 0) break;
            RobEntry* r = &rob[robHead];
            if (!r.valid || !r.completed) break;

            if (r.insn.isHalt) {
                r.valid = false;
                robHead = (robHead + 1u) % ROB_SIZE;
                robCount--;
                stats.commits++;
                coreHalted = true;
                break;
            }

            if (r.isStore) {
                StoreQueueEntry* sqe = &sq[sqHead];
                storeMem(mem.ptr, sqe.addr, sqe.data, sqe.size);
                sqe.valid = false;
                sqHead = (sqHead + 1u) % SQ_SIZE;
                sqCount--;
            }

            if (r.isLoad) {
                lq[lqHead].valid = false;
                lqHead = (lqHead + 1u) % LQ_SIZE;
                lqCount--;
            }

            if (r.isSpecBranch) {
                pred.trainAtCommit(r.pc, r.insn, r.preGhr, r.actualTaken, r.actualNextPc);
                bob[bobHead].valid = false;
                bobHead = (bobHead + 1u) % BOB_SIZE;
                bobCount--;
            }

            if (r.rd != 0) {
                prf.archRat[r.rd] = r.newPhys;
                prf.reclaimReg(r.oldPhys);
                stats.prfReclaims++;
            }

            r.valid = false;
            robHead = (robHead + 1u) % ROB_SIZE;
            robCount--;
            stats.commits++;
        }
    }

    void squashQueuesAfter(ulong keepSeq) {
        // ROB
        uint keptRob = 0;
        for (uint i = 0; i < robCount; i++) {
            uint idx = (robHead + i) % ROB_SIZE;
            if (rob[idx].seqNum <= keepSeq) {
                keptRob++;
            } else {
                rob[idx].valid = false;
            }
        }
        robCount = keptRob;
        robTail = (robHead + keptRob) % ROB_SIZE;

        // BOB
        uint keptBob = 0;
        for (uint i = 0; i < bobCount; i++) {
            uint idx = (bobHead + i) % BOB_SIZE;
            if (bob[idx].seqNum <= keepSeq) {
                keptBob++;
            } else {
                bob[idx].valid = false;
            }
        }
        bobCount = keptBob;
        bobTail = (bobHead + keptBob) % BOB_SIZE;

        // Load Queue
        uint keptLq = 0;
        for (uint i = 0; i < lqCount; i++) {
            uint idx = (lqHead + i) % LQ_SIZE;
            if (lq[idx].seqNum <= keepSeq) {
                keptLq++;
            } else {
                lq[idx].valid = false;
            }
        }
        lqCount = keptLq;
        lqTail = (lqHead + keptLq) % LQ_SIZE;

        // Store Queue
        uint keptSq = 0;
        for (uint i = 0; i < sqCount; i++) {
            uint idx = (sqHead + i) % SQ_SIZE;
            if (sq[idx].seqNum <= keepSeq) {
                keptSq++;
            } else {
                sq[idx].valid = false;
            }
        }
        sqCount = keptSq;
        sqTail = (sqHead + keptSq) % SQ_SIZE;

        // Issue Queue
        for (uint i = 0; i < IQ_SIZE; i++) {
            if (iq[i].valid && iq[i].seqNum > keepSeq) {
                iq[i].valid = false;
            }
        }

        // Execution pipes
        for (uint i = 0; i < NUM_ALU_PIPES; i++) {
            if (aluPipes[i].busy && aluPipes[i].seqNum > keepSeq) {
                aluPipes[i].busy = false;
                aluPipes[i].done = false;
            }
        }
        for (uint i = 0; i < NUM_MEM_PIPES; i++) {
            if (memPipes[i].busy && memPipes[i].seqNum > keepSeq) {
                memPipes[i].busy = false;
                memPipes[i].done = false;
            }
        }

        // Decode buffer
        memset(decodeBuf.ptr, 0, decodeBuf.sizeof);
        decHead = 0;
        decTail = 0;
        decCount = 0;
    }

    bool stageWritebackAndRecovery() {
        bool anyMispredict = false;
        ulong oldestMispredSeq = ulong.max;
        int oldestMispredBobIdx = -1;
        uint oldestMispredNextPc = 0;
        bool oldestMispredTaken = false;
        bool oldestMispredIsCond = false;
        uint oldestMispredPreGhr = 0;

        void processSlot(ExecSlot* slot) {
            if (!slot.busy || !slot.done) return;

            if (slot.kind == PipeKind.STORE_AGU) {
                sq[slot.lsqIdx].addr = slot.result;
                sq[slot.lsqIdx].addrValid = true;
            } else {
                if (slot.dstPhys != 0) {
                    prf.data[slot.dstPhys] = slot.result;
                    prf.ready[slot.dstPhys] = true;
                }
                if (slot.kind == PipeKind.LOAD) {
                    lq[slot.lsqIdx].completed = true;
                    if (slot.forwarded) stats.stlForwards++;
                }
                rob[slot.robIdx].completed = true;
                iq[slot.iqIdx].valid = false;

                if (slot.insn.isBranch || slot.insn.isJalr) {
                    RobEntry* r = &rob[slot.robIdx];
                    r.actualTaken = slot.branchTaken;
                    r.actualNextPc = slot.nextPc;
                    bool mispred = (slot.nextPc != r.predNextPc) ||
                                   (slot.insn.isBranch && (slot.branchTaken != r.predTaken));
                    r.mispredicted = mispred;

                    BobEntry* b = &bob[slot.bobIdx];
                    b.resolved = true;
                    b.mispredicted = mispred;
                    b.actualTaken = slot.branchTaken;
                    b.actualNextPc = slot.nextPc;

                    if (mispred && slot.seqNum < oldestMispredSeq) {
                        anyMispredict = true;
                        oldestMispredSeq = slot.seqNum;
                        oldestMispredBobIdx = slot.bobIdx;
                        oldestMispredNextPc = slot.nextPc;
                        oldestMispredTaken = slot.branchTaken;
                        oldestMispredIsCond = slot.insn.isBranch;
                        oldestMispredPreGhr = r.preGhr;
                    }
                }
            }

            slot.busy = false;
            slot.done = false;
        }

        for (uint i = 0; i < NUM_ALU_PIPES; i++) {
            processSlot(&aluPipes[i]);
        }
        for (uint i = 0; i < NUM_MEM_PIPES; i++) {
            processSlot(&memPipes[i]);
        }

        if (anyMispredict) {
            stats.mispredicts++;
            stats.flushes++;
            BobEntry* b = &bob[oldestMispredBobIdx];
            memcpy(prf.specRat.ptr, b.specRatSnapshot.ptr, prf.specRat.sizeof);
            prf.restoreAllocCheckpoint(b.flAllocCountSnapshot);
            pred.restoreOnMispredict(oldestMispredIsCond, oldestMispredPreGhr, oldestMispredTaken, b.rasSnapshot);
            b.mispredicted = false;

            squashQueuesAfter(oldestMispredSeq);
            fetchHalted = false;
            fetchPc = oldestMispredNextPc;
            return true;
        }
        return false;
    }

    ulong forwardAndLoad(ulong ldAddr, ubyte ldSize, bool isSigned, ulong ldSeq, out bool forwarded) {
        ubyte[8] buf;
        for (uint i = 0; i < ldSize; i++) {
            buf[i] = mem[(ldAddr + i) & GUEST_MEM_MASK];
        }
        forwarded = false;

        // Walk SQ in age order (oldest to youngest) so younger overlapping stores overwrite older ones
        for (uint i = 0; i < sqCount; i++) {
            uint idx = (sqHead + i) % SQ_SIZE;
            StoreQueueEntry* st = &sq[idx];
            if (!st.valid || st.seqNum >= ldSeq) break;
            if (!st.addrValid || !st.dataValid) continue;
            if (!addrRangesOverlap(ldAddr, ldSize, st.addr, st.size)) continue;

            for (uint sb = 0; sb < st.size; sb++) {
                ulong sByteAddr = (st.addr + sb) & GUEST_MEM_MASK;
                for (uint lb = 0; lb < ldSize; lb++) {
                    if (((ldAddr + lb) & GUEST_MEM_MASK) == sByteAddr) {
                        buf[lb] = cast(ubyte)((st.data >> (sb * 8u)) & 0xFFUL);
                        forwarded = true;
                    }
                }
            }
        }

        ulong val = 0;
        for (uint i = 0; i < ldSize; i++) {
            val |= cast(ulong)buf[i] << (i * 8u);
        }
        if (ldSize == 4 && isSigned) {
            val = cast(ulong)cast(long)cast(int)(val & 0xFFFF_FFFFUL);
        }
        return val;
    }

    bool canLoadIssue(ulong ldAddr, ubyte ldSize, ulong ldSeq) {
        for (uint i = 0; i < sqCount; i++) {
            uint idx = (sqHead + i) % SQ_SIZE;
            StoreQueueEntry* st = &sq[idx];
            if (!st.valid || st.seqNum >= ldSeq) break;
            if (!st.addrValid) return false;
            if (addrRangesOverlap(ldAddr, ldSize, st.addr, st.size)) {
                if (!st.dataValid) return false;
            }
        }
        return true;
    }

    void stageIssue() {
        // Complete Store-Data phase for stores whose address and data are both ready
        for (uint i = 0; i < IQ_SIZE; i++) {
            IqEntry* e = &iq[i];
            if (!e.valid || !e.insn.isStore || e.dataDone) continue;
            StoreQueueEntry* st = &sq[e.lsqIdx];
            if (st.addrValid && prf.ready[e.src2Phys]) {
                st.data = prf.data[e.src2Phys];
                st.dataValid = true;
                e.dataDone = true;
                rob[e.robIdx].completed = true;
                e.valid = false;
            }
        }

        // Issue up to NUM_ALU_PIPES ALU/MUL/BR instructions oldest-first
        for (uint p = 0; p < NUM_ALU_PIPES; p++) {
            if (aluPipes[p].busy) continue;

            int bestIdx = -1;
            ulong bestSeq = ulong.max;
            for (uint i = 0; i < IQ_SIZE; i++) {
                IqEntry* e = &iq[i];
                if (!e.valid || e.issued || e.insn.isLoad || e.insn.isStore) continue;
                if (e.insn.hasRs1 && !prf.ready[e.src1Phys]) continue;
                if (e.insn.hasRs2 && !prf.ready[e.src2Phys]) continue;
                if (e.seqNum < bestSeq) {
                    bestSeq = e.seqNum;
                    bestIdx = cast(int)i;
                }
            }
            if (bestIdx < 0) break;

            IqEntry* e = &iq[bestIdx];
            e.issued = true;
            ExecSlot* s = &aluPipes[p];
            s.busy = true;
            s.done = false;
            s.kind = (e.insn.isBranch || e.insn.isJump) ? PipeKind.BRANCH : PipeKind.ALU;
            s.remCycles = e.insn.isMul ? 3u : 1u;
            s.seqNum = e.seqNum;
            s.robIdx = e.robIdx;
            s.iqIdx = cast(uint)bestIdx;
            s.lsqIdx = -1;
            s.bobIdx = rob[e.robIdx].bobIdx;
            s.pc = e.pc;
            s.insn = e.insn;
            s.dstPhys = e.dstPhys;
            s.opA = e.insn.hasRs1 ? prf.data[e.src1Phys] : 0UL;
            s.opB = e.insn.hasRs2 ? prf.data[e.src2Phys] : 0UL;
            s.forwarded = false;
        }

        // Issue up to NUM_MEM_PIPES Load / Store-AGU instructions oldest-first
        for (uint p = 0; p < NUM_MEM_PIPES; p++) {
            if (memPipes[p].busy) continue;

            int bestIdx = -1;
            ulong bestSeq = ulong.max;
            ulong bestLdAddr = 0;
            ulong bestLdVal = 0;
            bool bestForwarded = false;
            bool bestIsLoad = false;

            for (uint i = 0; i < IQ_SIZE; i++) {
                IqEntry* e = &iq[i];
                if (!e.valid) continue;
                if (e.insn.isStore) {
                    if (e.addrIssued) continue;
                    if (e.insn.hasRs1 && !prf.ready[e.src1Phys]) continue;
                    if (e.seqNum < bestSeq) {
                        bestSeq = e.seqNum;
                        bestIdx = cast(int)i;
                        bestIsLoad = false;
                    }
                } else if (e.insn.isLoad) {
                    if (e.issued) continue;
                    if (e.insn.hasRs1 && !prf.ready[e.src1Phys]) continue;
                    ulong base = e.insn.hasRs1 ? prf.data[e.src1Phys] : 0UL;
                    ulong ldAddr = (base + cast(ulong)e.insn.imm) & GUEST_MEM_MASK;
                    if (!canLoadIssue(ldAddr, e.insn.memSize, e.seqNum)) continue;
                    if (e.seqNum < bestSeq) {
                        bestSeq = e.seqNum;
                        bestIdx = cast(int)i;
                        bestIsLoad = true;
                        bestLdAddr = ldAddr;
                    }
                }
            }
            if (bestIdx < 0) break;

            IqEntry* e = &iq[bestIdx];
            ExecSlot* s = &memPipes[p];
            s.busy = true;
            s.done = false;
            s.seqNum = e.seqNum;
            s.robIdx = e.robIdx;
            s.iqIdx = cast(uint)bestIdx;
            s.lsqIdx = e.lsqIdx;
            s.bobIdx = -1;
            s.pc = e.pc;
            s.insn = e.insn;
            s.dstPhys = e.dstPhys;

            if (bestIsLoad) {
                bestLdVal = forwardAndLoad(bestLdAddr, e.insn.memSize, e.insn.memSigned, e.seqNum, bestForwarded);
                e.issued = true;
                lq[e.lsqIdx].issued = true;
                lq[e.lsqIdx].addr = bestLdAddr;
                lq[e.lsqIdx].loadedVal = bestLdVal;
                lq[e.lsqIdx].forwarded = bestForwarded;

                s.kind = PipeKind.LOAD;
                s.remCycles = 2u;
                s.result = bestLdVal;
                s.forwarded = bestForwarded;
            } else {
                e.addrIssued = true;
                s.kind = PipeKind.STORE_AGU;
                s.remCycles = 1u;
                s.opA = e.insn.hasRs1 ? prf.data[e.src1Phys] : 0UL;
                s.forwarded = false;
            }
        }
    }

    void stageExecuteTick() {
        void tickSlot(ExecSlot* s) {
            if (!s.busy || s.done) return;
            if (s.remCycles > 0) s.remCycles--;
            if (s.remCycles == 0) {
                s.done = true;
                final switch (s.kind) {
                    case PipeKind.NONE:
                        break;
                    case PipeKind.ALU:
                        s.result = evalAlu(s.insn, s.opA, s.opB, s.pc);
                        break;
                    case PipeKind.BRANCH:
                        s.result = evalAlu(s.insn, s.opA, s.opB, s.pc);
                        if (s.insn.isBranch) {
                            s.branchTaken = evalBranchTaken(s.insn.op, s.opA, s.opB);
                            s.nextPc = s.branchTaken
                                ? cast(uint)(cast(long)s.pc + s.insn.imm * 4L)
                                : (s.pc + 4u);
                        } else if (s.insn.op == Opcode.JAL) {
                            s.branchTaken = true;
                            s.nextPc = cast(uint)(cast(long)s.pc + s.insn.imm * 4L);
                        } else if (s.insn.op == Opcode.JALR) {
                            s.branchTaken = true;
                            s.nextPc = cast(uint)((s.opA + cast(ulong)s.insn.imm) & ~3UL);
                        }
                        break;
                    case PipeKind.STORE_AGU:
                        s.result = (s.opA + cast(ulong)s.insn.imm) & GUEST_MEM_MASK;
                        break;
                    case PipeKind.LOAD:
                        // Value already captured at issue via forwardAndLoad
                        break;
                }
            }
        }

        for (uint i = 0; i < NUM_ALU_PIPES; i++) {
            tickSlot(&aluPipes[i]);
        }
        for (uint i = 0; i < NUM_MEM_PIPES; i++) {
            tickSlot(&memPipes[i]);
        }
    }

    int findFreeIqSlot() {
        for (uint i = 0; i < IQ_SIZE; i++) {
            if (!iq[i].valid) return cast(int)i;
        }
        return -1;
    }

    void stageRenameDispatch() {
        for (uint w = 0; w < FETCH_WIDTH; w++) {
            if (decCount == 0) break;
            DecodeEntry* de = &decodeBuf[decHead];
            if (!de.valid) break;

            bool needsIq = (de.insn.op != Opcode.NOP && !de.insn.isHalt);
            int iqIdx = needsIq ? findFreeIqSlot() : -1;
            if (robCount >= ROB_SIZE) break;
            if (needsIq && iqIdx < 0) break;
            if (de.insn.isLoad && lqCount >= LQ_SIZE) break;
            if (de.insn.isStore && sqCount >= SQ_SIZE) break;
            bool isSpecBr = de.insn.isBranch || de.insn.isJalr;
            if (isSpecBr && bobCount >= BOB_SIZE) break;
            if (de.insn.hasRd && prf.freeCount() == 0) break;

            // Dequeue from Decode Buffer
            DecodeEntry d = *de;
            de.valid = false;
            decHead = (decHead + 1u) % DECODE_BUF_SIZE;
            decCount--;

            ulong seq = nextSeqNum++;

            // Read source physical registers BEFORE updating specRat (intra-cycle RAW forwarding!)
            ushort src1Phys = d.insn.hasRs1 ? prf.specRat[d.insn.rs1] : 0;
            ushort src2Phys = d.insn.hasRs2 ? prf.specRat[d.insn.rs2] : 0;

            ushort oldPhys = 0;
            ushort newPhys = 0;
            if (d.insn.hasRd) {
                oldPhys = prf.specRat[d.insn.rd];
                newPhys = prf.allocReg();
                prf.specRat[d.insn.rd] = newPhys;
            }

            uint rIdx = robTail;
            robTail = (robTail + 1u) % ROB_SIZE;
            robCount++;

            int lsqIdx = -1;
            if (d.insn.isLoad) {
                lsqIdx = cast(int)lqTail;
                lqTail = (lqTail + 1u) % LQ_SIZE;
                lqCount++;
                LoadQueueEntry* lqe = &lq[lsqIdx];
                lqe.valid = true;
                lqe.issued = false;
                lqe.completed = false;
                lqe.seqNum = seq;
                lqe.robIdx = rIdx;
                lqe.dstPhys = newPhys;
                lqe.size = d.insn.memSize;
                lqe.isSigned = d.insn.memSigned;
                lqe.addr = 0;
                lqe.loadedVal = 0;
                lqe.forwarded = false;
            } else if (d.insn.isStore) {
                lsqIdx = cast(int)sqTail;
                sqTail = (sqTail + 1u) % SQ_SIZE;
                sqCount++;
                StoreQueueEntry* sqe = &sq[lsqIdx];
                sqe.valid = true;
                sqe.addrValid = false;
                sqe.dataValid = false;
                sqe.seqNum = seq;
                sqe.robIdx = rIdx;
                sqe.size = d.insn.memSize;
                sqe.addr = 0;
                sqe.data = 0;
            }

            int bIdx = -1;
            if (isSpecBr) {
                stats.specBranches++;
                bIdx = cast(int)bobTail;
                bobTail = (bobTail + 1u) % BOB_SIZE;
                bobCount++;
                BobEntry* b = &bob[bIdx];
                b.valid = true;
                b.resolved = false;
                b.mispredicted = false;
                b.seqNum = seq;
                b.robIdx = rIdx;
                b.isCondBranch = d.insn.isBranch;
                b.preGhr = d.preGhr;
                b.predTaken = d.predTaken;
                b.actualTaken = false;
                b.actualNextPc = 0;
                memcpy(b.specRatSnapshot.ptr, prf.specRat.ptr, prf.specRat.sizeof);
                b.flAllocCountSnapshot = prf.flAllocCount;
                b.rasSnapshot = d.postRas;
            }

            RobEntry* r = &rob[rIdx];
            r.valid = true;
            r.completed = !needsIq;
            r.pc = d.pc;
            r.seqNum = seq;
            r.insn = d.insn;
            r.rd = d.insn.hasRd ? d.insn.rd : 0;
            r.oldPhys = oldPhys;
            r.newPhys = newPhys;
            r.isStore = d.insn.isStore;
            r.isLoad = d.insn.isLoad;
            r.lsqIdx = lsqIdx;
            r.bobIdx = bIdx;
            r.isSpecBranch = isSpecBr;
            r.preGhr = d.preGhr;
            r.predTaken = d.predTaken;
            r.predNextPc = d.predNextPc;
            r.actualTaken = false;
            r.actualNextPc = 0;
            r.mispredicted = false;
            r.usedBtb = d.usedBtb;
            r.usedRas = d.usedRas;

            if (needsIq) {
                IqEntry* ie = &iq[iqIdx];
                ie.valid = true;
                ie.issued = false;
                ie.addrIssued = false;
                ie.dataDone = false;
                ie.seqNum = seq;
                ie.robIdx = rIdx;
                ie.pc = d.pc;
                ie.insn = d.insn;
                ie.src1Phys = src1Phys;
                ie.src2Phys = src2Phys;
                ie.dstPhys = newPhys;
                ie.lsqIdx = lsqIdx;
            }
        }
    }

    void stageFetchDecode(const(uint)* imem, uint imemCount) {
        if (fetchHalted) return;
        uint imemBytes = imemCount * 4u;

        for (uint f = 0; f < FETCH_WIDTH; f++) {
            if (decCount >= DECODE_BUF_SIZE) break;
            if ((fetchPc & 3u) != 0 || fetchPc >= imemBytes) break;

            uint raw = imem[fetchPc >> 2];
            DecodedInsn insn = decodeInsn(raw);
            PredResult pr = pred.predict(fetchPc, insn);

            if (pr.usedBtb) stats.btbHits++;
            if (pr.usedRas) stats.rasHits++;

            DecodeEntry* de = &decodeBuf[decTail];
            de.valid = true;
            de.pc = fetchPc;
            de.insn = insn;
            de.predTaken = pr.taken;
            de.predNextPc = pr.nextPc;
            de.preGhr = pr.preGhr;
            de.postRas = pr.postRas;
            de.usedBtb = pr.usedBtb;
            de.usedRas = pr.usedRas;
            decTail = (decTail + 1u) % DECODE_BUF_SIZE;
            decCount++;

            if (insn.isHalt) {
                fetchHalted = true;
                fetchPc += 4u;
                break;
            }

            fetchPc = pr.nextPc;
            if (pr.taken) {
                break;
            }
        }
    }

    void run(const(uint)* imem, uint imemCount, const(ubyte)* initMem, ulong maxCycles) {
        reset(initMem);
        while (!coreHalted && stats.cycles < maxCycles) {
            stats.cycles++;
            stageCommit();
            if (coreHalted) break;

            bool redirected = stageWritebackAndRecovery();
            stageIssue();
            stageExecuteTick();
            stageRenameDispatch();
            if (!redirected) {
                stageFetchDecode(imem, imemCount);
            }
        }
        if (!coreHalted) {
            timedOut = true;
        }
    }

    void readArchRegs(ulong* outRegs) const {
        for (uint r = 0; r < NUM_ARCH_REGS; r++) {
            outRegs[r] = prf.data[prf.archRat[r]];
        }
    }
}
