module prf_rob;

import isa;
import predictor;

@nogc nothrow:

enum uint FETCH_WIDTH = 4;
enum uint DECODE_BUF_SIZE = 8;
enum uint NUM_PHYS_REGS = 128;
enum uint FREE_LIST_SIZE = 96;
enum uint ROB_SIZE = 64;
enum uint BOB_SIZE = 16;
enum uint IQ_SIZE = 48;
enum uint LQ_SIZE = 32;
enum uint SQ_SIZE = 32;
enum uint NUM_ALU_PIPES = 4;
enum uint NUM_MEM_PIPES = 2;

struct PrfFile {
@nogc nothrow:
    ulong[NUM_PHYS_REGS] data;
    bool[NUM_PHYS_REGS] ready;
    ushort[NUM_ARCH_REGS] archRat;
    ushort[NUM_ARCH_REGS] specRat;
    ushort[FREE_LIST_SIZE] freeList;
    ulong flAllocCount;
    ulong flFreeCount;

    void reset() {
        memset(data.ptr, 0, data.sizeof);
        memset(ready.ptr, 0, ready.sizeof);
        for (uint r = 0; r < NUM_ARCH_REGS; r++) {
            archRat[r] = cast(ushort)r;
            specRat[r] = cast(ushort)r;
            ready[r] = true;
        }
        for (uint i = 0; i < FREE_LIST_SIZE; i++) {
            freeList[i] = cast(ushort)(NUM_ARCH_REGS + i);
        }
        flAllocCount = 0;
        flFreeCount = 0;
    }

    uint freeCount() const {
        return cast(uint)(FREE_LIST_SIZE + flFreeCount - flAllocCount);
    }

    ushort allocReg() {
        uint idx = cast(uint)(flAllocCount % FREE_LIST_SIZE);
        ushort p = freeList[idx];
        flAllocCount++;
        ready[p] = false;
        data[p] = 0;
        return p;
    }

    void reclaimReg(ushort phys) {
        if (phys == 0) return;
        uint idx = cast(uint)(flFreeCount % FREE_LIST_SIZE);
        freeList[idx] = phys;
        flFreeCount++;
    }

    void restoreAllocCheckpoint(ulong savedAllocCount) {
        flAllocCount = savedAllocCount;
    }
}

struct DecodeEntry {
    bool valid;
    uint pc;
    DecodedInsn insn;
    bool predTaken;
    uint predNextPc;
    uint preGhr;
    RasState postRas;
    bool usedBtb;
    bool usedRas;
}

struct RobEntry {
    bool valid;
    bool completed;
    uint pc;
    ulong seqNum;
    DecodedInsn insn;
    ubyte rd;
    ushort oldPhys;
    ushort newPhys;
    bool isStore;
    bool isLoad;
    int lsqIdx;
    int bobIdx;
    bool isSpecBranch;
    uint preGhr;
    bool predTaken;
    uint predNextPc;
    bool actualTaken;
    uint actualNextPc;
    bool mispredicted;
    bool usedBtb;
    bool usedRas;
}

struct BobEntry {
    bool valid;
    bool resolved;
    bool mispredicted;
    ulong seqNum;
    uint robIdx;
    bool isCondBranch;
    uint preGhr;
    bool predTaken;
    bool actualTaken;
    uint actualNextPc;
    ushort[NUM_ARCH_REGS] specRatSnapshot;
    ulong flAllocCountSnapshot;
    RasState rasSnapshot;
}

struct IqEntry {
    bool valid;
    bool issued;
    bool addrIssued;
    bool dataDone;
    ulong seqNum;
    uint robIdx;
    uint pc;
    DecodedInsn insn;
    ushort src1Phys;
    ushort src2Phys;
    ushort dstPhys;
    int lsqIdx;
}

struct LoadQueueEntry {
    bool valid;
    bool issued;
    bool completed;
    ulong seqNum;
    uint robIdx;
    ushort dstPhys;
    ubyte size;
    bool isSigned;
    ulong addr;
    ulong loadedVal;
    bool forwarded;
}

struct StoreQueueEntry {
    bool valid;
    bool addrValid;
    bool dataValid;
    ulong seqNum;
    uint robIdx;
    ubyte size;
    ulong addr;
    ulong data;
}

enum PipeKind : ubyte {
    NONE = 0,
    ALU = 1,
    BRANCH = 2,
    LOAD = 3,
    STORE_AGU = 4,
}

struct ExecSlot {
    bool busy;
    bool done;
    PipeKind kind;
    uint remCycles;
    ulong seqNum;
    uint robIdx;
    uint iqIdx;
    int lsqIdx;
    int bobIdx;
    uint pc;
    DecodedInsn insn;
    ushort dstPhys;
    ulong opA;
    ulong opB;
    ulong result;
    bool branchTaken;
    uint nextPc;
    bool forwarded;
}
