module programs;

import isa;

@nogc nothrow:

struct GuestProgram {
    uint[MAX_PROGRAM_INSNS] code;
    uint count;
    ubyte[GUEST_MEM_SIZE] initMem;
}

private enum uint MAX_LABELS = 64;
private enum uint MAX_PATCHES = 256;

private enum PatchKind : ubyte {
    BRANCH_B = 0,
    JUMP_JAL = 1,
    ADDR_ADDI = 2,
}

private struct Patch {
    uint insnIdx;
    ubyte labelId;
    PatchKind kind;
}

private struct AsmBuilder {
@nogc nothrow:
    GuestProgram* prog;
    int[MAX_LABELS] labels;
    Patch[MAX_PATCHES] patches;
    uint patchCount;

    void init(GuestProgram* p) {
        prog = p;
        prog.count = 0;
        memset(prog.code.ptr, 0, prog.code.sizeof);
        memset(prog.initMem.ptr, 0, prog.initMem.sizeof);
        for (uint i = 0; i < MAX_LABELS; i++) labels[i] = -1;
        patchCount = 0;
    }

    void emit(uint insn) {
        if (prog.count < MAX_PROGRAM_INSNS) {
            prog.code[prog.count++] = insn;
        }
    }

    void mark(ubyte lbl) {
        if (lbl < MAX_LABELS) {
            labels[lbl] = cast(int)prog.count;
        }
    }

    void addPatch(uint idx, ubyte lbl, PatchKind kind) {
        if (patchCount < MAX_PATCHES) {
            patches[patchCount].insnIdx = idx;
            patches[patchCount].labelId = lbl;
            patches[patchCount].kind = kind;
            patchCount++;
        }
    }

    void r(Opcode op, uint rd, uint rs1, uint rs2) {
        emit(encR(op, rd, rs1, rs2));
    }

    void i(Opcode op, uint rd, uint rs1, int imm16) {
        emit(encI(op, rd, rs1, imm16));
    }

    void u(Opcode op, uint rd, int imm21) {
        emit(encU(op, rd, imm21));
    }

    void s(Opcode op, uint rs1, uint rs2, int imm11) {
        emit(encS(op, rs1, rs2, imm11));
    }

    void br(Opcode op, uint rs1, uint rs2, ubyte lbl) {
        uint idx = prog.count;
        emit(encB(op, rs1, rs2, 0));
        addPatch(idx, lbl, PatchKind.BRANCH_B);
    }

    void jal(uint rd, ubyte lbl) {
        uint idx = prog.count;
        emit(encU(Opcode.JAL, rd, 0));
        addPatch(idx, lbl, PatchKind.JUMP_JAL);
    }

    void la(uint rd, ubyte lbl) {
        uint idx = prog.count;
        emit(encI(Opcode.ADDI, rd, 0, 0));
        addPatch(idx, lbl, PatchKind.ADDR_ADDI);
    }

    void finalize() {
        for (uint p = 0; p < patchCount; p++) {
            uint idx = patches[p].insnIdx;
            int target = labels[patches[p].labelId];
            if (target < 0) continue;
            int diffWords = target - cast(int)idx;
            uint raw = prog.code[idx];
            final switch (patches[p].kind) {
                case PatchKind.BRANCH_B:
                    raw = (raw & 0x001F_FFFFu) | ((cast(uint)diffWords & 0x7FFu) << 21);
                    break;
                case PatchKind.JUMP_JAL:
                    raw = (raw & 0x0000_07FFu) | ((cast(uint)diffWords & 0x1FFFFFu) << 11);
                    break;
                case PatchKind.ADDR_ADDI:
                    int bytePc = target * 4;
                    raw = (raw & 0x0000_FFFFu) | ((cast(uint)bytePc & 0xFFFFu) << 16);
                    break;
            }
            prog.code[idx] = raw;
        }
    }
}

private ulong xorshift64(ref ulong state) {
    state ^= state << 13;
    state ^= state >> 7;
    state ^= state << 17;
    return state;
}

/// Program 1: Branchy Binary Search (256-element sorted table, 80 mixed hit/miss queries)
void buildBinarySearch(ref GuestProgram p) {
    AsmBuilder a;
    a.init(&p);

    enum uint N = 256;
    enum uint Q = 80;
    enum uint ARR_BASE = 0x0000;
    enum uint QRY_BASE = 0x0800;
    enum uint OUT_BASE = 0x0C00;

    // Sorted keys at 0x0000..0x07FF
    for (uint k = 0; k < N; k++) {
        ulong val = cast(ulong)(k * 9u + (k & 3u) * 2u + 17u);
        storeMem(p.initMem.ptr, ARR_BASE + k * 8u, val, 8);
    }
    // Pseudo-random query keys (~50% present, ~50% absent)
    ulong rng = 0x9E37_79B9_7F4A_7C15UL;
    for (uint q = 0; q < Q; q++) {
        ulong r = xorshift64(rng);
        uint idx = cast(uint)(r & 255u);
        ulong key = cast(ulong)(idx * 9u + (idx & 3u) * 2u + 17u);
        if ((r & 256u) != 0) key += 1u; // miss!
        storeMem(p.initMem.ptr, QRY_BASE + q * 8u, key, 8);
    }

    // Registers:
    // x1 = q (0..Q), x2 = Q (80), x3 = ARR_BASE (0), x4 = QRY_BASE, x5 = OUT_BASE
    // x10 = checksum, x11 = hits, x12 = totalProbes
    enum ubyte L_QUERY_LOOP = 1;
    enum ubyte L_BIN_LOOP   = 2;
    enum ubyte L_GO_RIGHT   = 3;
    enum ubyte L_FOUND      = 4;
    enum ubyte L_STORE_RES  = 5;
    enum ubyte L_DONE       = 6;

    a.i(Opcode.ADDI, 1, 0, 0);
    a.i(Opcode.ADDI, 2, 0, Q);
    a.i(Opcode.ADDI, 3, 0, ARR_BASE);
    a.i(Opcode.ADDI, 4, 0, QRY_BASE);
    a.i(Opcode.ADDI, 5, 0, OUT_BASE);
    a.i(Opcode.ADDI, 10, 0, 0);
    a.i(Opcode.ADDI, 11, 0, 0);
    a.i(Opcode.ADDI, 12, 0, 0);

    a.mark(L_QUERY_LOOP);
    a.br(Opcode.BGE, 1, 2, L_DONE);

    // x6 = qry[q]
    a.i(Opcode.SLLI, 7, 1, 3);
    a.r(Opcode.ADD, 7, 4, 7);
    a.i(Opcode.LD, 6, 7, 0);

    // lo = x13 = 0, hi = x14 = 255, res = x15 = -1
    a.i(Opcode.ADDI, 13, 0, 0);
    a.i(Opcode.ADDI, 14, 0, N - 1);
    a.i(Opcode.ADDI, 15, 0, -1);

    a.mark(L_BIN_LOOP);
    a.br(Opcode.BLT, 14, 13, L_STORE_RES); // if hi < lo -> miss

    a.i(Opcode.ADDI, 12, 12, 1);          // probes++
    a.r(Opcode.ADD, 16, 13, 14);          // mid = (lo + hi) >> 1
    a.i(Opcode.SRAI, 16, 16, 1);
    a.i(Opcode.SLLI, 17, 16, 3);
    a.r(Opcode.ADD, 17, 3, 17);
    a.i(Opcode.LD, 18, 17, 0);            // val = arr[mid]

    a.br(Opcode.BEQ, 18, 6, L_FOUND);
    a.br(Opcode.BLT, 18, 6, L_GO_RIGHT);

    // val > key -> hi = mid - 1
    a.i(Opcode.ADDI, 14, 16, -1);
    a.jal(0, L_BIN_LOOP);

    a.mark(L_GO_RIGHT);
    a.i(Opcode.ADDI, 13, 16, 1);
    a.jal(0, L_BIN_LOOP);

    a.mark(L_FOUND);
    a.i(Opcode.ADDI, 15, 16, 0);          // res = mid
    a.i(Opcode.ADDI, 11, 11, 1);          // hits++

    a.mark(L_STORE_RES);
    a.i(Opcode.SLLI, 7, 1, 3);
    a.r(Opcode.ADD, 7, 5, 7);
    a.s(Opcode.SD, 7, 15, 0);             // out[q] = res

    // checksum = checksum * 131 + (res ^ q)
    a.i(Opcode.ADDI, 19, 0, 131);
    a.r(Opcode.MUL, 10, 10, 19);
    a.r(Opcode.XOR, 20, 15, 1);
    a.r(Opcode.ADD, 10, 10, 20);

    a.i(Opcode.ADDI, 1, 1, 1);
    a.jal(0, L_QUERY_LOOP);

    a.mark(L_DONE);
    a.s(Opcode.SD, 5, 10, 640);
    a.emit(encHalt());
    a.finalize();
}

/// Program 2: Indirect Jump Dispatch / Bytecode VM State Machine + RAS Helper Calls
void buildIndirectDispatch(ref GuestProgram p) {
    AsmBuilder a;
    a.init(&p);

    enum uint JT_BASE = 0x0000;
    enum uint BC_BASE = 0x0100;
    enum uint VM_BASE = 0x0800;
    enum uint NUM_OPS = 240;

    // Seed VM scratch memory (16 x 64-bit)
    ulong rng = 0xD1B5_4A32_D192_ED03UL;
    for (uint m = 0; m < 16; m++) {
        storeMem(p.initMem.ptr, VM_BASE + m * 8u, xorshift64(rng), 8);
    }
    // Generate 240 packed VM instructions
    for (uint k = 0; k < NUM_OPS; k++) {
        ulong r = xorshift64(rng);
        uint op = cast(uint)(r & 7u);
        uint arg = cast(uint)((r >> 4) & 15u);
        uint imm = cast(uint)((r >> 8) & 0xFFu);
        uint insn = op | (arg << 8) | (imm << 16);
        storeMem(p.initMem.ptr, BC_BASE + k * 4u, insn, 4);
    }

    enum ubyte L_LOOP = 1;
    enum ubyte L_DONE = 2;
    enum ubyte L_MIX  = 3;
    enum ubyte L_H0   = 10;
    enum ubyte L_H1   = 11;
    enum ubyte L_H2   = 12;
    enum ubyte L_H3   = 13;
    enum ubyte L_H4   = 14;
    enum ubyte L_H5   = 15;
    enum ubyte L_H6   = 16;
    enum ubyte L_H7   = 17;
    enum ubyte L_H3_SKIP = 18;
    enum ubyte L_H7_SKIP = 19;

    // Initialize Jump Table in guest memory at JT_BASE
    // x3 = JT_BASE, x4 = BC_BASE, x5 = VM_BASE
    a.i(Opcode.ADDI, 3, 0, JT_BASE);
    a.i(Opcode.ADDI, 4, 0, BC_BASE);
    a.i(Opcode.ADDI, 5, 0, VM_BASE);

    ubyte[8] hLabels = [L_H0, L_H1, L_H2, L_H3, L_H4, L_H5, L_H6, L_H7];
    for (uint h = 0; h < 8; h++) {
        a.la(6, hLabels[h]);
        a.s(Opcode.SD, 3, 6, cast(int)(h * 8));
    }

    // x10 = acc, x11 = pcIdx (0..NUM_OPS), x12 = NUM_OPS, x13 = mulConst
    a.i(Opcode.ADDI, 10, 0, 12345);
    a.i(Opcode.ADDI, 11, 0, 0);
    a.i(Opcode.ADDI, 12, 0, NUM_OPS);
    a.u(Opcode.LUI, 13, 0x12345);
    a.i(Opcode.ORI, 13, 13, 0x6789);

    a.mark(L_LOOP);
    a.br(Opcode.BGE, 11, 12, L_DONE);

    // Fetch VM bytecode: w = LW(BC_BASE + pcIdx * 4)
    a.i(Opcode.SLLI, 14, 11, 2);
    a.r(Opcode.ADD, 14, 4, 14);
    a.i(Opcode.LW, 15, 14, 0);

    a.i(Opcode.ANDI, 16, 15, 7);       // x16 = op
    a.i(Opcode.SRLI, 17, 15, 8);
    a.i(Opcode.ANDI, 17, 17, 15);      // x17 = arg (0..15)
    a.i(Opcode.SRLI, 18, 15, 16);
    a.i(Opcode.ANDI, 18, 18, 0xFF);    // x18 = imm

    a.i(Opcode.ADDI, 11, 11, 1);       // pcIdx++

    // Indirect dispatch via Jump Table + JALR
    a.i(Opcode.SLLI, 19, 16, 3);
    a.r(Opcode.ADD, 19, 3, 19);
    a.i(Opcode.LD, 20, 19, 0);         // x20 = jt[op]
    a.i(Opcode.JALR, 0, 20, 0);        // indirect jump!

    // H0: acc += imm; acc ^= (acc << 3)
    a.mark(L_H0);
    a.r(Opcode.ADD, 10, 10, 18);
    a.i(Opcode.SLLI, 21, 10, 3);
    a.r(Opcode.XOR, 10, 10, 21);
    a.jal(0, L_LOOP);

    // H1: acc = acc * x13 + imm; call mix helper via JAL/RET
    a.mark(L_H1);
    a.r(Opcode.MUL, 10, 10, 13);
    a.r(Opcode.ADD, 10, 10, 18);
    a.jal(1, L_MIX);
    a.jal(0, L_LOOP);

    // H2: vm[arg] = vm[arg] + acc + imm (load-modify-store)
    a.mark(L_H2);
    a.i(Opcode.SLLI, 21, 17, 3);
    a.r(Opcode.ADD, 21, 5, 21);
    a.i(Opcode.LD, 22, 21, 0);
    a.r(Opcode.ADD, 22, 22, 10);
    a.r(Opcode.ADD, 22, 22, 18);
    a.s(Opcode.SD, 21, 22, 0);
    a.r(Opcode.XOR, 10, 10, 22);
    a.jal(0, L_LOOP);

    // H3: conditional branch on (acc & 1) -> call L_MIX or skip
    a.mark(L_H3);
    a.i(Opcode.ANDI, 21, 10, 1);
    a.br(Opcode.BEQ, 21, 0, L_H3_SKIP);
    a.jal(1, L_MIX);
    a.mark(L_H3_SKIP);
    a.r(Opcode.SUB, 10, 10, 18);
    a.jal(0, L_LOOP);

    // H4: byte & 32-bit store-forwarding on vm[arg]
    a.mark(L_H4);
    a.i(Opcode.SLLI, 21, 17, 3);
    a.r(Opcode.ADD, 21, 5, 21);
    a.s(Opcode.SW, 21, 10, 0);
    a.s(Opcode.SB, 21, 18, 0);
    a.i(Opcode.LW, 22, 21, 0);
    a.r(Opcode.ADD, 10, 10, 22);
    a.jal(0, L_LOOP);

    // H5: shift/xor mix
    a.mark(L_H5);
    a.i(Opcode.SRLI, 21, 10, 7);
    a.r(Opcode.XOR, 10, 10, 21);
    a.r(Opcode.ADD, 10, 10, 18);
    a.jal(0, L_LOOP);

    // H6: swap vm[arg] and vm[(arg+1)&15]
    a.mark(L_H6);
    a.i(Opcode.ADDI, 21, 17, 1);
    a.i(Opcode.ANDI, 21, 21, 15);
    a.i(Opcode.SLLI, 22, 17, 3);
    a.r(Opcode.ADD, 22, 5, 22);
    a.i(Opcode.SLLI, 23, 21, 3);
    a.r(Opcode.ADD, 23, 5, 23);
    a.i(Opcode.LD, 24, 22, 0);
    a.i(Opcode.LD, 25, 23, 0);
    a.s(Opcode.SD, 22, 25, 0);
    a.s(Opcode.SD, 23, 24, 0);
    a.r(Opcode.XOR, 10, 10, 24);
    a.jal(0, L_LOOP);

    // H7: conditional call + branch
    a.mark(L_H7);
    a.i(Opcode.ANDI, 21, 18, 1);
    a.br(Opcode.BEQ, 21, 0, L_H7_SKIP);
    a.r(Opcode.ADD, 10, 10, 17);
    a.jal(1, L_MIX);
    a.mark(L_H7_SKIP);
    a.i(Opcode.XORI, 10, 10, 0x5A5);
    a.jal(0, L_LOOP);

    // Helper subroutine L_MIX: mixes x10 and returns via JALR x0, x1, 0
    a.mark(L_MIX);
    a.i(Opcode.SLLI, 26, 10, 5);
    a.i(Opcode.SRLI, 27, 10, 11);
    a.r(Opcode.XOR, 10, 10, 26);
    a.r(Opcode.ADD, 10, 10, 27);
    a.i(Opcode.ADDI, 10, 10, 0x3C7);
    a.i(Opcode.JALR, 0, 1, 0);

    a.mark(L_DONE);
    a.s(Opcode.SD, 5, 10, 256);
    a.emit(encHalt());
    a.finalize();
}

/// Program 3: Pointer-Chasing Linked-List Traversal with Store-Forwarding Hazards
void buildLinkedListForwarding(ref GuestProgram p) {
    AsmBuilder a;
    a.init(&p);

    enum uint NUM_NODES = 64;
    enum uint NODE_STRIDE = 32;
    enum uint LIST_BASE = 0x0000;
    enum uint OUT_BASE = 0x1000;
    enum uint PASSES = 6;

    // Build deterministic permutation of 0..63 using Fisher-Yates
    uint[NUM_NODES] perm;
    for (uint i = 0; i < NUM_NODES; i++) perm[i] = i;
    ulong rng = 0xA24B_AED4_963E_E407UL;
    for (uint i = NUM_NODES - 1; i > 0; i--) {
        uint j = cast(uint)(xorshift64(rng) % (i + 1));
        uint tmp = perm[i];
        perm[i] = perm[j];
        perm[j] = tmp;
    }

    for (uint i = 0; i < NUM_NODES; i++) {
        uint cur = perm[i];
        long nextOff = (i + 1 < NUM_NODES) ? cast(long)(perm[i + 1] * NODE_STRIDE) : -1L;
        ulong addr = LIST_BASE + cur * NODE_STRIDE;
        storeMem(p.initMem.ptr, addr + 0, cast(ulong)nextOff, 8);
        storeMem(p.initMem.ptr, addr + 8, xorshift64(rng), 8);
        storeMem(p.initMem.ptr, addr + 16, xorshift64(rng), 4);
        storeMem(p.initMem.ptr, addr + 20, cur ^ 0x5Au, 1);
    }

    uint headOff = perm[0] * NODE_STRIDE;

    enum ubyte L_PASS_LOOP = 1;
    enum ubyte L_WALK_LOOP = 2;
    enum ubyte L_SKIP_ODD  = 3;
    enum ubyte L_DONE      = 4;

    // x1 = pass (0..PASSES), x2 = PASSES, x3 = headOff, x4 = OUT_BASE
    // x10 = acc
    a.i(Opcode.ADDI, 1, 0, 0);
    a.i(Opcode.ADDI, 2, 0, PASSES);
    a.i(Opcode.ADDI, 3, 0, cast(int)headOff);
    a.i(Opcode.ADDI, 4, 0, OUT_BASE);
    a.i(Opcode.ADDI, 10, 0, 0x777);

    a.mark(L_PASS_LOOP);
    a.br(Opcode.BGE, 1, 2, L_DONE);

    a.i(Opcode.ADDI, 5, 3, 0); // cur = headOff

    a.mark(L_WALK_LOOP);
    a.br(Opcode.BLT, 5, 0, L_PASS_LOOP); // if cur < 0 -> end of pass (wait: need pass++!)
    // Actually let's branch to L_NEXT_PASS when cur < 0!
    // Re-adjust: let's add L_NEXT_PASS below
    a.i(Opcode.LD, 6, 5, 0);   // x6 = cur.nextOff
    a.i(Opcode.LD, 7, 5, 8);   // x7 = cur.val64

    // Hazard 1: full 8-byte SD -> LD forwarding
    a.r(Opcode.XOR, 8, 7, 10);
    a.i(Opcode.ADDI, 8, 8, 0x135);
    a.s(Opcode.SD, 5, 8, 8);
    a.i(Opcode.LD, 9, 5, 8);   // forwarded 8 bytes!

    // Hazard 2: partial 1-byte SB into offset +8 -> 8-byte LD + 1-byte LBU forwarding
    a.i(Opcode.ANDI, 11, 9, 0xFF);
    a.i(Opcode.XORI, 11, 11, 0x3C);
    a.s(Opcode.SB, 5, 11, 8);  // partial overwrite byte 0 of +8
    a.i(Opcode.LD, 12, 5, 8);  // partial store-to-load forward!
    a.i(Opcode.LBU, 13, 5, 8); // 1-byte forward!

    // Hazard 3: 4-byte SW -> signed LW forwarding at offset +16
    a.r(Opcode.ADD, 14, 12, 13);
    a.s(Opcode.SW, 5, 14, 16);
    a.i(Opcode.LW, 15, 5, 16);

    // Data-dependent branch so speculative paths also hit forwarding hazards
    a.i(Opcode.ANDI, 16, 15, 1);
    a.br(Opcode.BEQ, 16, 0, L_SKIP_ODD);
    a.i(Opcode.ADDI, 10, 10, 0x41);
    a.r(Opcode.XOR, 10, 10, 15);
    a.mark(L_SKIP_ODD);

    a.r(Opcode.ADD, 10, 10, 12);
    a.i(Opcode.ADDI, 5, 6, 0); // cur = nextOff
    a.jal(0, L_WALK_LOOP);

    // Fix: wait — in L_WALK_LOOP above, if cur < 0 it jumped to L_PASS_LOOP without incrementing x1!
    // Let's do this cleanly by resetting and writing L_NEXT_PASS properly!
    a.init(&p);
    for (uint i = 0; i < NUM_NODES; i++) {
        uint cur = perm[i];
        long nextOff = (i + 1 < NUM_NODES) ? cast(long)(perm[i + 1] * NODE_STRIDE) : -1L;
        ulong addr = LIST_BASE + cur * NODE_STRIDE;
        storeMem(p.initMem.ptr, addr + 0, cast(ulong)nextOff, 8);
        storeMem(p.initMem.ptr, addr + 8, (cur * 0x1020304050607UL) ^ 0xCAFE_BABE_1234_5678UL, 8);
        storeMem(p.initMem.ptr, addr + 16, (cur * 0x9E37_79B1u) ^ 0xF00D_1234u, 4);
        storeMem(p.initMem.ptr, addr + 20, cur ^ 0x5Au, 1);
    }

    enum ubyte L_NEXT_PASS = 5;

    a.i(Opcode.ADDI, 1, 0, 0);
    a.i(Opcode.ADDI, 2, 0, PASSES);
    a.i(Opcode.ADDI, 3, 0, cast(int)headOff);
    a.i(Opcode.ADDI, 4, 0, OUT_BASE);
    a.i(Opcode.ADDI, 10, 0, 0x777);

    a.mark(L_PASS_LOOP);
    a.br(Opcode.BGE, 1, 2, L_DONE);

    a.i(Opcode.ADDI, 5, 3, 0);

    a.mark(L_WALK_LOOP);
    a.br(Opcode.BLT, 5, 0, L_NEXT_PASS);

    a.i(Opcode.LD, 6, 5, 0);   // nextOff
    a.i(Opcode.LD, 7, 5, 8);   // val64

    a.r(Opcode.XOR, 8, 7, 10);
    a.i(Opcode.ADDI, 8, 8, 0x135);
    a.s(Opcode.SD, 5, 8, 8);
    a.i(Opcode.LD, 9, 5, 8);   // full 8-byte STL forward

    a.i(Opcode.ANDI, 11, 9, 0xFF);
    a.i(Opcode.XORI, 11, 11, 0x3C);
    a.s(Opcode.SB, 5, 11, 8);  // partial 1-byte overwrite
    a.i(Opcode.LD, 12, 5, 8);  // partial 1-byte into 8-byte STL forward
    a.i(Opcode.LBU, 13, 5, 8); // 1-byte STL forward

    a.r(Opcode.ADD, 14, 12, 13);
    a.s(Opcode.SW, 5, 14, 16);
    a.i(Opcode.LW, 15, 5, 16); // 4-byte signed STL forward

    a.i(Opcode.ANDI, 16, 15, 1);
    a.br(Opcode.BEQ, 16, 0, L_SKIP_ODD);
    a.i(Opcode.ADDI, 10, 10, 0x41);
    a.r(Opcode.XOR, 10, 10, 15);
    a.mark(L_SKIP_ODD);

    a.r(Opcode.ADD, 10, 10, 12);
    a.i(Opcode.ADDI, 5, 6, 0);
    a.jal(0, L_WALK_LOOP);

    a.mark(L_NEXT_PASS);
    a.i(Opcode.SLLI, 17, 1, 3);
    a.r(Opcode.ADD, 17, 4, 17);
    a.s(Opcode.SD, 17, 10, 0);
    a.i(Opcode.ADDI, 1, 1, 1);
    a.jal(0, L_PASS_LOOP);

    a.mark(L_DONE);
    a.emit(encHalt());
    a.finalize();
}

/// Program 4: Iterative Quicksort Partitioning with Helper Calls (Frequent Branch Mispredicts)
void buildPartitionSort(ref GuestProgram p) {
    AsmBuilder a;
    a.init(&p);

    enum uint N = 64;
    enum uint ARR_BASE = 0x0000;
    enum uint STK_BASE = 0x1000;

    // Seed 64 signed 64-bit values with mixed positive/negative magnitudes
    ulong rng = 0x517C_C1B7_2722_0A95UL;
    for (uint i = 0; i < N; i++) {
        long v = cast(long)(xorshift64(rng) & 0xFFFF_FFFFUL) - 0x8000_0000L;
        storeMem(p.initMem.ptr, ARR_BASE + i * 8u, cast(ulong)v, 8);
    }

    enum ubyte L_QS_LOOP   = 1;
    enum ubyte L_PART_LOOP = 2;
    enum ubyte L_PART_SKIP = 3;
    enum ubyte L_PUSH_LEFT = 4;
    enum ubyte L_PUSH_RIGHT = 5;
    enum ubyte L_AFTER_PUSH = 6;
    enum ubyte L_VERIFY    = 7;
    enum ubyte L_SORT_DONE = 8;
    enum ubyte L_SWAP_FN   = 9;

    // x3 = ARR_BASE, x4 = STK_BASE, x5 = sp (byte offset from STK_BASE)
    // Push initial [0, N-1]
    a.i(Opcode.ADDI, 3, 0, ARR_BASE);
    a.i(Opcode.ADDI, 4, 0, STK_BASE);
    a.i(Opcode.ADDI, 5, 0, 0);

    a.i(Opcode.ADDI, 6, 0, 0);
    a.i(Opcode.ADDI, 7, 0, N - 1);
    a.s(Opcode.SD, 4, 6, 0);
    a.s(Opcode.SD, 4, 7, 8);
    a.i(Opcode.ADDI, 5, 0, 16);

    a.mark(L_QS_LOOP);
    a.br(Opcode.BEQ, 5, 0, L_SORT_DONE);

    // Pop [lo=x8, hi=x9]
    a.i(Opcode.ADDI, 5, 5, -16);
    a.r(Opcode.ADD, 10, 4, 5);
    a.i(Opcode.LD, 8, 10, 0);   // lo
    a.i(Opcode.LD, 9, 10, 8);   // hi
    a.br(Opcode.BGE, 8, 9, L_QS_LOOP);

    // Lomuto partition: pivot = arr[hi], i = lo (x11), j = lo (x12)
    a.i(Opcode.SLLI, 13, 9, 3);
    a.r(Opcode.ADD, 13, 3, 13);
    a.i(Opcode.LD, 14, 13, 0);  // x14 = pivot
    a.i(Opcode.ADDI, 11, 8, 0); // i = lo
    a.i(Opcode.ADDI, 12, 8, 0); // j = lo

    a.mark(L_PART_LOOP);
    a.br(Opcode.BGE, 12, 9, L_PART_SKIP); // j >= hi -> end partition

    a.i(Opcode.SLLI, 15, 12, 3);
    a.r(Opcode.ADD, 15, 3, 15);
    a.i(Opcode.LD, 16, 15, 0);  // x16 = arr[j]

    a.br(Opcode.BGE, 16, 14, L_PART_SKIP + 10); // arr[j] >= pivot -> skip swap
    // swap(arr[i], arr[j]) via JAL x1, L_SWAP_FN (x20=i, x21=j)
    a.i(Opcode.ADDI, 20, 11, 0);
    a.i(Opcode.ADDI, 21, 12, 0);
    a.jal(1, L_SWAP_FN);
    a.i(Opcode.ADDI, 11, 11, 1); // i++

    a.mark(L_PART_SKIP + 10);
    a.i(Opcode.ADDI, 12, 12, 1); // j++
    a.jal(0, L_PART_LOOP);

    // Partition end: swap(arr[i], arr[hi]) -> pivot index p = x11
    a.mark(L_PART_SKIP);
    a.i(Opcode.ADDI, 20, 11, 0);
    a.i(Opcode.ADDI, 21, 9, 0);
    a.jal(1, L_SWAP_FN);

    // Push [lo, p-1] if p - 1 > lo
    a.i(Opcode.ADDI, 17, 11, -1);
    a.br(Opcode.BGE, 8, 17, L_PUSH_RIGHT);
    a.r(Opcode.ADD, 10, 4, 5);
    a.s(Opcode.SD, 10, 8, 0);
    a.s(Opcode.SD, 10, 17, 8);
    a.i(Opcode.ADDI, 5, 5, 16);

    // Push [p+1, hi] if p + 1 < hi
    a.mark(L_PUSH_RIGHT);
    a.i(Opcode.ADDI, 18, 11, 1);
    a.br(Opcode.BGE, 18, 9, L_AFTER_PUSH);
    a.r(Opcode.ADD, 10, 4, 5);
    a.s(Opcode.SD, 10, 18, 0);
    a.s(Opcode.SD, 10, 9, 8);
    a.i(Opcode.ADDI, 5, 5, 16);

    a.mark(L_AFTER_PUSH);
    a.jal(0, L_QS_LOOP);

    // Swap subroutine: swaps arr[x20] and arr[x21], returns via JALR x0, x1, 0
    a.mark(L_SWAP_FN);
    a.br(Opcode.BEQ, 20, 21, L_PUSH_LEFT); // skip memory write if i == j
    a.i(Opcode.SLLI, 22, 20, 3);
    a.r(Opcode.ADD, 22, 3, 22);
    a.i(Opcode.SLLI, 23, 21, 3);
    a.r(Opcode.ADD, 23, 3, 23);
    a.i(Opcode.LD, 24, 22, 0);
    a.i(Opcode.LD, 25, 23, 0);
    a.s(Opcode.SD, 22, 25, 0);
    a.s(Opcode.SD, 23, 24, 0);
    a.mark(L_PUSH_LEFT);
    a.i(Opcode.JALR, 0, 1, 0);

    // Verify sorted order and compute checksum in x10
    a.mark(L_SORT_DONE);
    a.i(Opcode.ADDI, 10, 0, 0);
    a.i(Opcode.ADDI, 11, 0, 1); // sortedFlag = 1
    a.i(Opcode.ADDI, 12, 0, 0); // idx = 0
    a.i(Opcode.ADDI, 13, 0, N - 1);

    a.mark(L_VERIFY);
    a.br(Opcode.BGE, 12, 13, L_VERIFY + 10);
    a.i(Opcode.SLLI, 14, 12, 3);
    a.r(Opcode.ADD, 14, 3, 14);
    a.i(Opcode.LD, 15, 14, 0);
    a.i(Opcode.LD, 16, 14, 8);
    a.br(Opcode.BGE, 16, 15, L_VERIFY + 11);
    a.i(Opcode.ADDI, 11, 0, 0); // not sorted!
    a.mark(L_VERIFY + 11);
    a.r(Opcode.XOR, 10, 10, 15);
    a.i(Opcode.ADDI, 12, 12, 1);
    a.jal(0, L_VERIFY);

    a.mark(L_VERIFY + 10);
    a.s(Opcode.SD, 3, 10, 512);
    a.s(Opcode.SD, 3, 11, 520);
    a.emit(encHalt());
    a.finalize();
}
