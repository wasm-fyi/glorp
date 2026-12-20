module cairo_vm;

import felt252;
import cairo_isa;
import cairo_hints;

@nogc nothrow:

extern(C) @nogc nothrow {
    void* glorp_malloc(size_t size);
    void cairo_bh64_seg_zero(ulong dst, ulong bytes);
    void cairo_bh64_seg_copy(ulong dst, ulong src, ulong bytes);
    ulong cairo_bh64_verify_trace(ulong tracePtr, ulong count);
    ulong XXH64(const(void)* input, size_t len, ulong seed);
    void blake3_hasher_init(void* self);
    void blake3_hasher_update(void* self, const(void)* input, size_t input_len);
    void blake3_hasher_finalize(const(void)* self, ubyte* output, size_t out_len);
}

struct VmResult {
    bool ok;
    ulong steps;
    Felt finalTop;
    ulong traceHash;
    ulong memHash;
    ubyte[32] blakeCommit;
}

VmResult runCairoProgram(in CairoProgram prog) {
    VmResult res;
    res.ok = false;

    enum ulong MEM_CAP   = 2048;
    enum ulong TRACE_CAP = 4096;
    enum ulong CODE_BASE = 0;
    enum ulong EXEC_BASE = 512;

    MemCell* mem = cast(MemCell*)glorp_malloc(MemCell.sizeof * MEM_CAP);
    TraceEntry* trace = cast(TraceEntry*)glorp_malloc(TraceEntry.sizeof * TRACE_CAP);
    // Use bulk-memory (memory.fill) in memory64 to zero segments
    cairo_bh64_seg_zero(cast(ulong)mem, MemCell.sizeof * MEM_CAP);
    cairo_bh64_seg_zero(cast(ulong)trace, TraceEntry.sizeof * TRACE_CAP);

    // Load read-only program segment [CODE_BASE .. CODE_BASE + prog.len)
    foreach (i; 0 .. prog.len) {
        Felt w = prog.isImm[i] ? prog.immData[i] : feltFromU64(prog.words[i]);
        if (!memWriteOnce(mem, MEM_CAP, CODE_BASE + i, w, 0u)) {
            return res;
        }
    }

    // Set up initial root frame [EXEC_BASE] = sentinel fp, [EXEC_BASE+1] = haltPc
    ulong fp = EXEC_BASE + 2;
    ulong ap = EXEC_BASE + 2;
    ulong pc = CODE_BASE + prog.startPc;
    ulong haltAddr = CODE_BASE + prog.haltPc;

    if (!memWriteOnce(mem, MEM_CAP, EXEC_BASE, feltFromU64(EXEC_BASE), 0u)) return res;
    if (!memWriteOnce(mem, MEM_CAP, EXEC_BASE + 1, feltFromU64(haltAddr), 0u)) return res;

    ulong step = 0;
    while (pc != haltAddr) {
        if (step >= TRACE_CAP || pc >= CODE_BASE + prog.len) {
            return res;
        }

        // Execute any registered non-deterministic hint at current PC before decoding
        foreach (hi; 0 .. prog.nHints) {
            if (prog.hints[hi].pc == pc - CODE_BASE) {
                if (!executeHint(prog.hints[hi], mem, MEM_CAP, ap, fp)) {
                    return res;
                }
            }
        }

        uint codeIdx = cast(uint)(pc - CODE_BASE);
        DecodedInsn insn = decodeInsn(prog.words[codeIdx]);

        // Record trace cell before state transition
        trace[step] = TraceEntry(pc, ap, fp, insn.opcode, (insn.apUpdate << 4) | insn.pcUpdate);

        // Compute addresses
        ulong dstAddr = cast(ulong)(cast(long)(insn.dstReg == REG_FP ? fp : ap) + insn.offDst);
        ulong op0Addr = cast(ulong)(cast(long)(insn.op0Reg == REG_FP ? fp : ap) + insn.offOp0);

        Felt op0Val = FELT_ZERO;
        bool hasOp0 = memRead(mem, MEM_CAP, op0Addr, op0Val);

        ulong op1Addr = 0;
        switch (insn.op1Src) {
            case OP1_DBL_OP0:
                if (!hasOp0) return res;
                op1Addr = cast(ulong)(cast(long)op0Val.d[0] + insn.offOp1);
                break;
            case OP1_IMM:
                op1Addr = cast(ulong)(cast(long)pc + insn.offOp1);
                break;
            case OP1_FP:
                op1Addr = cast(ulong)(cast(long)fp + insn.offOp1);
                break;
            case OP1_AP:
                op1Addr = cast(ulong)(cast(long)ap + insn.offOp1);
                break;
            default:
                return res;
        }

        Felt op1Val = FELT_ZERO;
        bool hasOp1 = memRead(mem, MEM_CAP, op1Addr, op1Val);

        Felt dstVal = FELT_ZERO;
        bool hasDst = memRead(mem, MEM_CAP, dstAddr, dstVal);

        // Compute res
        Felt resVal = FELT_ZERO;
        bool hasRes = false;
        if (insn.pcUpdate != PC_JNZ) {
            switch (insn.resLogic) {
                case RES_OP1:
                    if (hasOp1) { resVal = op1Val; hasRes = true; }
                    break;
                case RES_ADD:
                    if (hasOp0 && hasOp1) { resVal = feltAdd(op0Val, op1Val); hasRes = true; }
                    break;
                case RES_MUL:
                    if (hasOp0 && hasOp1) { resVal = feltMul(op0Val, op1Val); hasRes = true; }
                    break;
                default:
                    break;
            }
        }

        // Opcode semantics & write-once hole inference
        if (insn.opcode == OPCODE_ASSERT_EQ) {
            if (hasDst && hasRes) {
                if (!feltEq(dstVal, resVal)) return res;
            } else if (!hasDst && hasRes) {
                if (!memWriteOnce(mem, MEM_CAP, dstAddr, resVal, 0u)) return res;
                dstVal = resVal;
                hasDst = true;
            } else if (hasDst && !hasRes) {
                // Deduce missing op1 or op0 when possible
                if (insn.resLogic == RES_OP1 && !hasOp1) {
                    if (!memWriteOnce(mem, MEM_CAP, op1Addr, dstVal, 0u)) return res;
                    op1Val = dstVal;
                    resVal = dstVal;
                    hasOp1 = true;
                    hasRes = true;
                } else {
                    return res;
                }
            } else {
                return res;
            }
        } else if (insn.opcode == OPCODE_CALL) {
            if (!memWriteOnce(mem, MEM_CAP, ap, feltFromU64(fp), 0u)) return res;
            if (!memWriteOnce(mem, MEM_CAP, ap + 1, feltFromU64(pc + insn.size), 0u)) return res;
        }

        // Next PC
        ulong nextPc = pc;
        switch (insn.pcUpdate) {
            case PC_REGULAR:
                nextPc = pc + insn.size;
                break;
            case PC_ABS:
                if (!hasRes) return res;
                nextPc = resVal.d[0];
                break;
            case PC_REL:
                if (!hasRes) return res;
                nextPc = cast(ulong)(cast(long)pc + cast(long)resVal.d[0]);
                // Handle negative field-encoded relative offsets: if resVal > P/2, subtract P
                if (resVal.d[3] != 0 || resVal.d[0] > 0x7FFFFFFFUL) {
                    Felt neg = feltNeg(resVal);
                    if (neg.d[3] == 0 && neg.d[0] < 0x7FFFFFFFUL) {
                        nextPc = pc - neg.d[0];
                    }
                }
                break;
            case PC_JNZ:
                if (!hasDst || !hasOp1) return res;
                if (feltIsZero(dstVal)) {
                    nextPc = pc + insn.size;
                } else {
                    if (op1Val.d[3] != 0 || op1Val.d[0] > 0x7FFFFFFFUL) {
                        Felt neg = feltNeg(op1Val);
                        nextPc = pc - neg.d[0];
                    } else {
                        nextPc = pc + op1Val.d[0];
                    }
                }
                break;
            default:
                return res;
        }

        // Next AP and FP
        ulong nextAp = ap;
        ulong nextFp = fp;
        if (insn.opcode == OPCODE_CALL) {
            nextAp = ap + 2;
            nextFp = ap + 2;
        } else {
            switch (insn.apUpdate) {
                case AP_SAME: nextAp = ap; break;
                case AP_ADD:
                    if (!hasRes) return res;
                    nextAp = ap + resVal.d[0];
                    break;
                case AP_INC: nextAp = ap + 1; break;
                default: return res;
            }
            if (insn.opcode == OPCODE_RET) {
                if (!hasDst) return res;
                nextFp = dstVal.d[0];
            }
        }

        pc = nextPc;
        ap = nextAp;
        fp = nextFp;
        step++;
    }

    // Record final halt state entry if room
    if (step < TRACE_CAP) {
        trace[step] = TraceEntry(pc, ap, fp, OPCODE_NOP, 0);
        step++;
    }

    // Verify trace continuity in Wasm memory64 using branch-hinted WAT verifier
    ulong th = cairo_bh64_verify_trace(cast(ulong)trace, step);
    if ((th >> 48) == 0xDEADUL) {
        return res;
    }

    // Copy active execution segment into shadow buffer using bulk-memory memory.copy
    ulong activeCells = (ap > EXEC_BASE) ? (ap - EXEC_BASE) : 1;
    MemCell* shadow = cast(MemCell*)glorp_malloc(MemCell.sizeof * activeCells);
    cairo_bh64_seg_copy(cast(ulong)shadow, cast(ulong)&mem[EXEC_BASE], MemCell.sizeof * activeCells);

    Felt topVal = FELT_ZERO;
    if (ap > EXEC_BASE) {
        memRead(mem, MEM_CAP, ap - 1, topVal);
    }

    // Commit trace + execution segment with BLAKE3 (1900 bytes opaque context buffer)
    ubyte[2048] hasher;
    blake3_hasher_init(hasher.ptr);
    blake3_hasher_update(hasher.ptr, trace, TraceEntry.sizeof * step);
    blake3_hasher_update(hasher.ptr, shadow, MemCell.sizeof * activeCells);
    blake3_hasher_finalize(hasher.ptr, res.blakeCommit.ptr, 32);

    res.memHash = XXH64(shadow, MemCell.sizeof * activeCells, th);
    res.traceHash = th;
    res.steps = step;
    res.finalTop = topVal;
    res.ok = true;
    return res;
}
