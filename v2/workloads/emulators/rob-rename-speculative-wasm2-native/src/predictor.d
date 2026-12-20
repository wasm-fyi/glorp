module predictor;

import isa;

@nogc nothrow:

enum uint GHR_BITS = 10;
enum uint PHT_SIZE = 1u << GHR_BITS;
enum uint GHR_MASK = PHT_SIZE - 1u;
enum uint BTB_SIZE = 256;
enum uint BTB_MASK = BTB_SIZE - 1u;
enum uint RAS_DEPTH = 16;

struct RasState {
@nogc nothrow:
    uint[RAS_DEPTH] stack;
    uint top;
    uint count;

    void reset() {
        memset(stack.ptr, 0, stack.sizeof);
        top = 0;
        count = 0;
    }

    void push(uint addr) {
        stack[top] = addr;
        top = (top + 1u) & (RAS_DEPTH - 1u);
        if (count < RAS_DEPTH) count++;
    }

    uint pop() {
        if (count == 0) return 0;
        top = (top - 1u) & (RAS_DEPTH - 1u);
        count--;
        return stack[top];
    }
}

struct BtbEntry {
    bool valid;
    uint tag;
    uint target;
}

struct PredResult {
    bool taken;
    uint nextPc;
    uint preGhr;
    RasState postRas;
    bool usedBtb;
    bool usedRas;
}

struct BranchPredictor {
@nogc nothrow:
    ubyte[PHT_SIZE] pht;
    BtbEntry[BTB_SIZE] btb;
    uint ghr;
    RasState ras;

    void reset() {
        // Weakly not-taken (1) initially so branches warm up realistically
        memset(pht.ptr, 1, pht.sizeof);
        memset(btb.ptr, 0, btb.sizeof);
        ghr = 0;
        ras.reset();
    }

    PredResult predict(uint pc, ref const(DecodedInsn) insn) {
        PredResult res;
        res.preGhr = ghr;
        res.nextPc = pc + 4u;

        if (insn.isBranch) {
            uint idx = ((pc >> 2) ^ ghr) & GHR_MASK;
            bool taken = (pht[idx] >= 2);
            res.taken = taken;
            if (taken) {
                res.nextPc = cast(uint)(cast(long)pc + insn.imm * 4L);
            }
            ghr = ((ghr << 1) | (taken ? 1u : 0u)) & GHR_MASK;
        } else if (insn.op == Opcode.JAL) {
            res.taken = true;
            res.nextPc = cast(uint)(cast(long)pc + insn.imm * 4L);
            if (insn.rd == 1 || insn.rd == 5) {
                ras.push(pc + 4u);
            }
        } else if (insn.op == Opcode.JALR) {
            res.taken = true;
            bool isRet = (insn.rd == 0) && (insn.rs1 == 1 || insn.rs1 == 5) && (insn.imm == 0);
            bool isCall = (insn.rd == 1 || insn.rd == 5);
            if (isRet && ras.count > 0) {
                res.nextPc = ras.pop();
                res.usedRas = true;
            } else {
                uint bidx = (pc >> 2) & BTB_MASK;
                if (btb[bidx].valid && btb[bidx].tag == (pc >> 2)) {
                    res.nextPc = btb[bidx].target;
                    res.usedBtb = true;
                } else {
                    res.nextPc = pc + 4u;
                }
            }
            if (isCall) {
                ras.push(pc + 4u);
            }
        }

        res.postRas = ras;
        return res;
    }

    void restoreOnMispredict(bool isCondBranch, uint preGhr, bool actualTaken, ref const(RasState) savedRas) {
        ras = savedRas;
        if (isCondBranch) {
            ghr = ((preGhr << 1) | (actualTaken ? 1u : 0u)) & GHR_MASK;
        } else {
            ghr = preGhr;
        }
    }

    void trainAtCommit(uint pc, ref const(DecodedInsn) insn, uint preGhr, bool actualTaken, uint actualTarget) {
        if (insn.isBranch) {
            uint idx = ((pc >> 2) ^ preGhr) & GHR_MASK;
            ubyte cnt = pht[idx];
            if (actualTaken) {
                if (cnt < 3) pht[idx] = cast(ubyte)(cnt + 1);
            } else {
                if (cnt > 0) pht[idx] = cast(ubyte)(cnt - 1);
            }
        } else if (insn.isJalr) {
            bool isRet = (insn.rd == 0) && (insn.rs1 == 1 || insn.rs1 == 5) && (insn.imm == 0);
            if (!isRet) {
                uint bidx = (pc >> 2) & BTB_MASK;
                btb[bidx].valid = true;
                btb[bidx].tag = pc >> 2;
                btb[bidx].target = actualTarget;
            }
        }
    }
}
