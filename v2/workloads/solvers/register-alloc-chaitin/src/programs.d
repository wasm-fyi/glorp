module programs;

import ir_types;

@nogc nothrow:

void resetProgram(RegAllocWorkspace* ws, int num_pregs, int num_caller_saved) {
    ws.num_pregs = num_pregs;
    ws.num_caller_saved = num_caller_saved;
    ws.num_regs = num_pregs;
    ws.num_blocks = 0;
    ws.num_instrs = 0;
}

int newVReg(RegAllocWorkspace* ws) {
    return ws.num_regs++;
}

int beginBlock(RegAllocWorkspace* ws, int loop_depth) {
    int bid = ws.num_blocks++;
    BasicBlock* bb = &ws.blocks[bid];
    bb.first_instr = ws.num_instrs;
    bb.instr_count = 0;
    bb.num_succ = 0;
    bb.succ[0] = -1;
    bb.succ[1] = -1;
    bb.loop_depth = loop_depth;
    return bid;
}

void setSucc1(RegAllocWorkspace* ws, int b, int s0) {
    ws.blocks[b].num_succ = 1;
    ws.blocks[b].succ[0] = s0;
}

void setSucc2(RegAllocWorkspace* ws, int b, int s0, int s1) {
    ws.blocks[b].num_succ = 2;
    ws.blocks[b].succ[0] = s0;
    ws.blocks[b].succ[1] = s1;
}

void emit(RegAllocWorkspace* ws, int bid, ubyte op, int dst, int src0, int src1, int imm = 0) {
    int idx = ws.num_instrs++;
    Instr* ins = &ws.instrs[idx];
    ins.op = op;
    ins.dst = cast(short)dst;
    ins.src0 = cast(short)src0;
    ins.src1 = cast(short)src1;
    ins.imm = cast(short)imm;
    ins.dead = 0;
    ws.blocks[bid].instr_count++;
}

/// Program 0: Exact ABI + Coalescing Diamond Self-Check (K = 6, 3 caller-saved r0..r2)
/// Exercises George precolored coalescing, Briggs temp coalescing, and OP_CALL clobbering.
void buildDiamondAbiTest(RegAllocWorkspace* ws) {
    resetProgram(ws, 6, 3);
    int a = newVReg(ws);
    int b = newVReg(ws);
    int c = newVReg(ws);
    int d = newVReg(ws);
    int e = newVReg(ws);
    int f = newVReg(ws);
    int g = newVReg(ws);

    // B0: entry receives args in r0, r1
    int b0 = beginBlock(ws, 0);
    emit(ws, b0, OP_MOV, a, 0, NO_REG);      // copy from arg r0
    emit(ws, b0, OP_MOV, b, 1, NO_REG);      // copy from arg r1
    emit(ws, b0, OP_ADD, c, a, b);
    emit(ws, b0, OP_CMP, NO_REG, c, b);

    // B1: call path (a, b live across call -> must get callee-saved r3..r5!)
    int b1 = beginBlock(ws, 0);
    emit(ws, b1, OP_MOV, 0, c, NO_REG);
    emit(ws, b1, OP_CALL, 0, 0, NO_REG);
    emit(ws, b1, OP_MOV, d, 0, NO_REG);
    emit(ws, b1, OP_ADD, e, d, a);

    // B2: alt path
    int b2 = beginBlock(ws, 0);
    emit(ws, b2, OP_MUL, f, a, b);
    emit(ws, b2, OP_MOV, e, f, NO_REG);

    // B3: merge + return in r0
    int b3 = beginBlock(ws, 0);
    emit(ws, b3, OP_ADD, g, e, b);
    emit(ws, b3, OP_MOV, 0, g, NO_REG);
    emit(ws, b3, OP_RET, NO_REG, 0, NO_REG);

    setSucc2(ws, b0, b1, b2);
    setSucc1(ws, b1, b3);
    setSucc1(ws, b2, b3);
}

/// Program 1: Unrolled 4x4 Matrix Multiply Kernel (high register pressure, forces spilling under K=8)
void buildMatMul4x4Kernel(RegAllocWorkspace* ws, int K) {
    resetProgram(ws, K, 4);
    int baseA = newVReg(ws);
    int baseB = newVReg(ws);
    int baseC = newVReg(ws);
    int kIdx  = newVReg(ws);
    int kLim  = newVReg(ws);

    int[16] acc;
    foreach (i; 0 .. 16) acc[i] = newVReg(ws);
    int[4] aRow;
    int[4] bCol;
    foreach (i; 0 .. 4) {
        aRow[i] = newVReg(ws);
        bCol[i] = newVReg(ws);
    }
    int prod = newVReg(ws);
    int sumTmp = newVReg(ws);

    // B0: prologue
    int b0 = beginBlock(ws, 0);
    emit(ws, b0, OP_MOV, baseA, 0, NO_REG);
    emit(ws, b0, OP_MOV, baseB, 1, NO_REG);
    emit(ws, b0, OP_MOV, baseC, 2, NO_REG);
    emit(ws, b0, OP_CONST, kIdx, NO_REG, NO_REG, 0);
    emit(ws, b0, OP_CONST, kLim, NO_REG, NO_REG, 4);
    foreach (i; 0 .. 16) {
        emit(ws, b0, OP_CONST, acc[i], NO_REG, NO_REG, 0);
    }

    // B1: inner K-loop (loop_depth = 2 -> 64x spill weight!)
    // All 16 accumulators are simultaneously live across the loop!
    int b1 = beginBlock(ws, 2);
    foreach (r; 0 .. 4) {
        emit(ws, b1, OP_LOAD, aRow[r], baseA, NO_REG, r * 16);
        emit(ws, b1, OP_LOAD, bCol[r], baseB, NO_REG, r * 4);
    }
    foreach (r; 0 .. 4) {
        foreach (c; 0 .. 4) {
            int idx = r * 4 + c;
            emit(ws, b1, OP_MUL, prod, aRow[r], bCol[c]);
            emit(ws, b1, OP_ADD, sumTmp, acc[idx], prod);
            emit(ws, b1, OP_MOV, acc[idx], sumTmp, NO_REG);
        }
    }
    emit(ws, b1, OP_ADD, kIdx, kIdx, baseA);
    emit(ws, b1, OP_CMP, NO_REG, kIdx, kLim);

    // B2: epilogue store all 16 accumulators
    int b2 = beginBlock(ws, 0);
    foreach (i; 0 .. 16) {
        emit(ws, b2, OP_STORE, NO_REG, baseC, acc[i], i * 4);
    }
    emit(ws, b2, OP_MOV, 0, acc[0], NO_REG);
    emit(ws, b2, OP_RET, NO_REG, 0, NO_REG);

    setSucc1(ws, b0, b1);
    setSucc2(ws, b1, b1, b2);
}

/// Program 2: Nested 2D Stencil Loop with SSA Phi-Copy Webs (heavy coalescing + loop weighting)
void buildStencilPhiLoop(RegAllocWorkspace* ws, int K) {
    resetProgram(ws, K, 4);
    ulong rng = 0x123456789ABCDEF0UL;

    int ptrIn  = newVReg(ws);
    int ptrOut = newVReg(ws);
    int outerI = newVReg(ws);
    int innerJ = newVReg(ws);
    int lim    = newVReg(ws);

    // 10 loop-carried SSA state temps with parallel phi copies
    int[10] phiVar;
    int[10] nextVar;
    int[10] workTmp;
    foreach (k; 0 .. 10) {
        phiVar[k] = newVReg(ws);
        nextVar[k] = newVReg(ws);
        workTmp[k] = newVReg(ws);
    }

    // B0: entry
    int b0 = beginBlock(ws, 0);
    emit(ws, b0, OP_MOV, ptrIn, 0, NO_REG);
    emit(ws, b0, OP_MOV, ptrOut, 1, NO_REG);
    emit(ws, b0, OP_MOV, lim, 2, NO_REG);
    emit(ws, b0, OP_CONST, outerI, NO_REG, NO_REG, 0);
    foreach (k; 0 .. 10) {
        emit(ws, b0, OP_LOAD, phiVar[k], ptrIn, NO_REG, k * 4);
    }

    // B1: outer header (depth 1)
    int b1 = beginBlock(ws, 1);
    emit(ws, b1, OP_CONST, innerJ, NO_REG, NO_REG, 0);
    emit(ws, b1, OP_CMP, NO_REG, outerI, lim);

    // B2: inner stencil body (depth 2)
    int b2 = beginBlock(ws, 2);
    foreach (k; 0 .. 10) {
        int left  = phiVar[(k + 9) % 10];
        int mid   = phiVar[k];
        int right = phiVar[(k + 1) % 10];
        emit(ws, b2, OP_ADD, workTmp[k], left, right);
        if ((splitmix64(rng) & 1UL) == 0) {
            emit(ws, b2, OP_ADD, nextVar[k], workTmp[k], mid);
        } else {
            emit(ws, b2, OP_XOR, nextVar[k], workTmp[k], mid);
        }
    }
    // Phi-elimination copies back into loop-carried temps
    foreach (k; 0 .. 10) {
        emit(ws, b2, OP_MOV, phiVar[k], nextVar[k], NO_REG);
    }
    emit(ws, b2, OP_ADD, innerJ, innerJ, ptrIn);
    emit(ws, b2, OP_CMP, NO_REG, innerJ, lim);

    // B3: outer latch (depth 1) with an ABI call boundary
    int b3 = beginBlock(ws, 1);
    emit(ws, b3, OP_MOV, 0, phiVar[0], NO_REG);
    emit(ws, b3, OP_MOV, 1, phiVar[5], NO_REG);
    emit(ws, b3, OP_CALL, 0, 0, 1);
    emit(ws, b3, OP_ADD, phiVar[0], phiVar[0], 0);
    emit(ws, b3, OP_ADD, outerI, outerI, ptrOut);
    emit(ws, b3, OP_CMP, NO_REG, outerI, lim);

    // B4: exit
    int b4 = beginBlock(ws, 0);
    int res = newVReg(ws);
    emit(ws, b4, OP_MOV, res, phiVar[0], NO_REG);
    foreach (k; 1 .. 10) {
        emit(ws, b4, OP_ADD, res, res, phiVar[k]);
    }
    emit(ws, b4, OP_STORE, NO_REG, ptrOut, res, 0);
    emit(ws, b4, OP_MOV, 0, res, NO_REG);
    emit(ws, b4, OP_RET, NO_REG, 0, NO_REG);

    setSucc1(ws, b0, b1);
    setSucc2(ws, b1, b2, b4);
    setSucc2(ws, b2, b2, b3);
    setSucc2(ws, b3, b1, b4);
}

/// Program 3: Multi-Block State Machine Dispatcher with Multiple Call Barriers (12 blocks)
void buildDispatcherCfg(RegAllocWorkspace* ws, int K) {
    resetProgram(ws, K, 4);
    ulong rng = 0xCAFEBABE11223344UL;

    int[14] state;
    foreach (i; 0 .. 14) state[i] = newVReg(ws);
    int[12] localTmp;
    foreach (i; 0 .. 12) localTmp[i] = newVReg(ws);

    // B0: init from incoming args
    int b0 = beginBlock(ws, 0);
    foreach (i; 0 .. 4) {
        emit(ws, b0, OP_MOV, state[i], i, NO_REG);
    }
    foreach (i; 4 .. 14) {
        emit(ws, b0, OP_LOAD, state[i], state[i & 3], NO_REG, i * 8);
    }

    // Create 10 diamond/loop handler blocks
    int[10] blk;
    foreach (k; 0 .. 10) {
        int depth = (k >= 2 && k <= 7) ? 1 : 0;
        blk[k] = beginBlock(ws, depth);

        for (int step = 0; step < 6; ++step) {
            int s0 = state[cast(int)(splitmix64(rng) % 14)];
            int s1 = state[cast(int)(splitmix64(rng) % 14)];
            int lt = localTmp[cast(int)(splitmix64(rng) % 12)];
            int dst = state[cast(int)(splitmix64(rng) % 14)];
            ubyte op = cast(ubyte)(OP_ADD + (splitmix64(rng) % 4)); // ADD/SUB/MUL/XOR
            emit(ws, blk[k], op, lt, s0, s1);
            emit(ws, blk[k], OP_MOV, dst, lt, NO_REG);
        }

        // Insert ABI call barriers on odd blocks
        if ((k & 1) == 1) {
            emit(ws, blk[k], OP_MOV, 0, state[k % 14], NO_REG);
            emit(ws, blk[k], OP_MOV, 1, state[(k + 3) % 14], NO_REG);
            emit(ws, blk[k], OP_CALL, 0, 0, 1);
            emit(ws, blk[k], OP_XOR, state[k % 14], state[k % 14], 0);
        }
        emit(ws, blk[k], OP_CMP, NO_REG, state[0], state[k % 14]);
    }

    // Final exit block
    int bExit = beginBlock(ws, 0);
    int acc = newVReg(ws);
    emit(ws, bExit, OP_MOV, acc, state[0], NO_REG);
    foreach (i; 1 .. 14) {
        emit(ws, bExit, OP_XOR, acc, acc, state[i]);
    }
    emit(ws, bExit, OP_MOV, 0, acc, NO_REG);
    emit(ws, bExit, OP_RET, NO_REG, 0, NO_REG);

    setSucc1(ws, b0, blk[0]);
    setSucc2(ws, blk[0], blk[1], blk[2]);
    setSucc2(ws, blk[1], blk[3], blk[4]);
    setSucc2(ws, blk[2], blk[4], blk[5]);
    setSucc2(ws, blk[3], blk[6], blk[2]); // back-edge
    setSucc2(ws, blk[4], blk[6], blk[7]);
    setSucc2(ws, blk[5], blk[7], blk[8]);
    setSucc2(ws, blk[6], blk[8], blk[3]); // back-edge
    setSucc2(ws, blk[7], blk[9], blk[4]); // back-edge
    setSucc2(ws, blk[8], blk[9], bExit);
    setSucc1(ws, blk[9], bExit);
}

/// Program 4: ARX Cryptographic Mixing Network (dense 16-word live clique + heavy move renaming)
void buildArxCryptoNetwork(RegAllocWorkspace* ws, int K) {
    resetProgram(ws, K, 4);
    int base = newVReg(ws);
    int rounds = newVReg(ws);
    int zero = newVReg(ws);

    int[16] s;
    int[16] t;
    foreach (i; 0 .. 16) {
        s[i] = newVReg(ws);
        t[i] = newVReg(ws);
    }

    int b0 = beginBlock(ws, 0);
    emit(ws, b0, OP_MOV, base, 0, NO_REG);
    emit(ws, b0, OP_MOV, rounds, 1, NO_REG);
    emit(ws, b0, OP_CONST, zero, NO_REG, NO_REG, 0);
    foreach (i; 0 .. 16) {
        emit(ws, b0, OP_LOAD, s[i], base, NO_REG, i * 4);
    }

    // 4 ChaCha-like quarter-rounds in a loop (loop_depth = 1)
    int b1 = beginBlock(ws, 1);
    for (int qr = 0; qr < 4; ++qr) {
        int a = qr;
        int b = qr + 4;
        int c = qr + 8;
        int d = qr + 12;

        emit(ws, b1, OP_ADD, t[a], s[a], s[b]);
        emit(ws, b1, OP_XOR, t[d], s[d], t[a]);
        emit(ws, b1, OP_ADD, t[c], s[c], t[d]);
        emit(ws, b1, OP_XOR, t[b], s[b], t[c]);

        // Move-renaming back into state words
        emit(ws, b1, OP_MOV, s[a], t[a], NO_REG);
        emit(ws, b1, OP_MOV, s[b], t[b], NO_REG);
        emit(ws, b1, OP_MOV, s[c], t[c], NO_REG);
        emit(ws, b1, OP_MOV, s[d], t[d], NO_REG);
    }
    // Diagonal mix
    for (int qr = 0; qr < 4; ++qr) {
        int a = qr;
        int b = ((qr + 1) & 3) + 4;
        int c = ((qr + 2) & 3) + 8;
        int d = ((qr + 3) & 3) + 12;

        emit(ws, b1, OP_ADD, t[a], s[a], s[b]);
        emit(ws, b1, OP_XOR, t[d], s[d], t[a]);
        emit(ws, b1, OP_ADD, t[c], s[c], t[d]);
        emit(ws, b1, OP_XOR, t[b], s[b], t[c]);

        emit(ws, b1, OP_MOV, s[a], t[a], NO_REG);
        emit(ws, b1, OP_MOV, s[b], t[b], NO_REG);
        emit(ws, b1, OP_MOV, s[c], t[c], NO_REG);
        emit(ws, b1, OP_MOV, s[d], t[d], NO_REG);
    }
    emit(ws, b1, OP_SUB, rounds, rounds, base);
    emit(ws, b1, OP_CMP, NO_REG, rounds, zero);

    int b2 = beginBlock(ws, 0);
    foreach (i; 0 .. 16) {
        emit(ws, b2, OP_STORE, NO_REG, base, s[i], i * 4);
    }
    emit(ws, b2, OP_MOV, 0, s[0], NO_REG);
    emit(ws, b2, OP_RET, NO_REG, 0, NO_REG);

    setSucc1(ws, b0, b1);
    setSucc2(ws, b1, b1, b2);
}
