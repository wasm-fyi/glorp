module cairo_programs;

import felt252;
import cairo_isa;

@nogc nothrow:

extern(C) @nogc nothrow {
    void* glorp_malloc(size_t size);
}

/// Simple Cairo bytecode assembler buffer
struct Asm {
@nogc nothrow:
    ulong* words;
    Felt* imms;
    ubyte* isImm;
    CairoHint* hints;
    uint len;
    uint nHints;
    uint cap;
    uint hintCap;

    void initAsm(uint maxWords, uint maxHints) {
        words = cast(ulong*)glorp_malloc(ulong.sizeof * maxWords);
        imms  = cast(Felt*)glorp_malloc(Felt.sizeof * maxWords);
        isImm = cast(ubyte*)glorp_malloc(ubyte.sizeof * maxWords);
        hints = cast(CairoHint*)glorp_malloc(CairoHint.sizeof * maxHints);
        len = 0;
        nHints = 0;
        cap = maxWords;
        hintCap = maxHints;
        foreach (i; 0 .. maxWords) {
            words[i] = 0;
            imms[i] = FELT_ZERO;
            isImm[i] = 0;
        }
    }

    uint emit1(ulong w) {
        uint pc = len;
        words[len] = w;
        isImm[len] = 0;
        len++;
        return pc;
    }

    uint emit2(ulong w, in Felt imm) {
        uint pc = len;
        words[len] = w;
        isImm[len] = 0;
        len++;
        words[len] = imm.d[0];
        imms[len] = imm;
        isImm[len] = 1;
        len++;
        return pc;
    }

    void addHint(ulong pc, uint kind, int dstOff, int arg0Off, int arg1Off = 0) {
        if (nHints < hintCap) {
            hints[nHints++] = CairoHint(pc, kind, dstOff, arg0Off, arg1Off);
        }
    }

    /// [ap + dstOff] = imm; ap++ (if incAp)
    uint emitAssignImm(int dstOff, in Felt imm, bool incAp = true) {
        return emit2(
            encodeInsn(dstOff, -1, 1, REG_AP, REG_FP, OP1_IMM, RES_OP1, PC_REGULAR, incAp ? AP_INC : AP_SAME, OPCODE_ASSERT_EQ),
            imm
        );
    }

    /// [dstReg + dstOff] = [op0Reg + op0Off] + [op1Src + op1Off]; ap++
    uint emitAdd(int dstOff, uint dstReg, int op0Off, uint op0Reg, int op1Off, uint op1Src, bool incAp = true) {
        return emit1(encodeInsn(dstOff, op0Off, op1Off, dstReg, op0Reg, op1Src, RES_ADD, PC_REGULAR, incAp ? AP_INC : AP_SAME, OPCODE_ASSERT_EQ));
    }

    /// [dstReg + dstOff] = [op0Reg + op0Off] * [op1Src + op1Off]; ap++
    uint emitMul(int dstOff, uint dstReg, int op0Off, uint op0Reg, int op1Off, uint op1Src, bool incAp = true) {
        return emit1(encodeInsn(dstOff, op0Off, op1Off, dstReg, op0Reg, op1Src, RES_MUL, PC_REGULAR, incAp ? AP_INC : AP_SAME, OPCODE_ASSERT_EQ));
    }

    /// [dstReg + dstOff] = [op0Reg + op0Off] + imm; ap++
    uint emitAddImm(int dstOff, uint dstReg, int op0Off, uint op0Reg, in Felt imm, bool incAp = true) {
        return emit2(
            encodeInsn(dstOff, op0Off, 1, dstReg, op0Reg, OP1_IMM, RES_ADD, PC_REGULAR, incAp ? AP_INC : AP_SAME, OPCODE_ASSERT_EQ),
            imm
        );
    }

    /// [dstReg + dstOff] = [op0Reg + op0Off] * imm; ap++
    uint emitMulImm(int dstOff, uint dstReg, int op0Off, uint op0Reg, in Felt imm, bool incAp = true) {
        return emit2(
            encodeInsn(dstOff, op0Off, 1, dstReg, op0Reg, OP1_IMM, RES_MUL, PC_REGULAR, incAp ? AP_INC : AP_SAME, OPCODE_ASSERT_EQ),
            imm
        );
    }

    /// [dstReg + dstOff] = [op1Src + op1Off]; ap++
    uint emitCopy(int dstOff, uint dstReg, int op1Off, uint op1Src, bool incAp = true) {
        return emit1(encodeInsn(dstOff, -1, op1Off, dstReg, REG_FP, op1Src, RES_OP1, PC_REGULAR, incAp ? AP_INC : AP_SAME, OPCODE_ASSERT_EQ));
    }

    /// jmp rel relOff if [dstReg + dstOff] != 0
    uint emitJnzImm(int dstOff, uint dstReg, long relOff) {
        return emit2(
            encodeInsn(dstOff, -1, 1, dstReg, REG_FP, OP1_IMM, RES_UNCONSTRAINED, PC_JNZ, AP_SAME, OPCODE_NOP),
            feltFromI64(relOff)
        );
    }

    /// jmp rel relOff
    uint emitJmpRelImm(long relOff) {
        return emit2(
            encodeInsn(-1, -1, 1, REG_FP, REG_FP, OP1_IMM, RES_OP1, PC_REL, AP_SAME, OPCODE_NOP),
            feltFromI64(relOff)
        );
    }

    /// call rel relOff
    uint emitCallRelImm(long relOff) {
        return emit2(
            encodeInsn(0, 1, 1, REG_AP, REG_AP, OP1_IMM, RES_OP1, PC_REL, AP_SAME, OPCODE_CALL),
            feltFromI64(relOff)
        );
    }

    /// ret: fp = [fp - 2], pc = [fp - 1]
    uint emitRet() {
        return emit1(encodeInsn(-2, -1, -1, REG_FP, REG_FP, OP1_FP, RES_OP1, PC_ABS, AP_SAME, OPCODE_RET));
    }
}

/// Build Program 1: Iterative Fibonacci(42) + Cassini identity verification via hint
CairoProgram buildFibCassiniProgram() {
    Asm a;
    a.initAsm(128, 8);

    // Memory starts with ap = fp.
    // Push args/state on stack:
    // [ap+0] = 0 (a = F_0)
    // [ap+1] = 1 (b = F_1)
    // [ap+2] = 42 (counter)
    a.emitAssignImm(0, feltFromU64(0));   // ap -> +1
    a.emitAssignImm(0, feltFromU64(1));   // ap -> +2
    a.emitAssignImm(0, feltFromU64(42));  // ap -> +3

    // Loop body at pc = loopPc:
    // Layout before iteration: [ap-3] = F_i, [ap-2] = F_{i+1}, [ap-1] = rem
    // Push next_a = [ap-2], next_b = [ap-3] + [ap-2], next_rem = [ap-1] + (-1)
    uint loopPc = a.len;
    a.emitCopy(0, REG_AP, -2, OP1_AP, true);             // [ap] = F_{i+1}, ap++
    a.emitAdd(0, REG_AP, -4, REG_AP, -3, OP1_AP, true);  // [ap] = F_i + F_{i+1}, ap++
    a.emitAddImm(0, REG_AP, -3, REG_AP, feltFromI64(-1), true); // [ap] = rem - 1, ap++
    uint jnzPc = a.len;
    a.emitJnzImm(-1, REG_AP, cast(long)loopPc - cast(long)jnzPc);

    // After 42 steps: [ap-3] = F_42, [ap-2] = F_43, [ap-1] = 0.
    // Verify F_42 * inv(F_42) == 1 using a non-deterministic hint!
    uint hintPc = a.len;
    a.addHint(hintPc, HINT_INV_AT_AP, 0, -3); // [ap+0] = inv([ap-3])
    // Assert [ap-3] * [ap+0] == 1 (write check into [ap+1] then assert == 1)
    a.emitMul(1, REG_AP, -3, REG_AP, 0, OP1_AP, true); // [ap+1] = F_42 * inv, ap++ -> now [ap] is prod? wait: dstOff=1 writes to ap+1, incAp makes ap'=ap+1, so prod is at [ap'+0]!
    // Wait: let's keep ap accounting crystal clear:
    // Before emitMul: hint wrote [ap+0] = inv.
    // emitMul with dstOff=1, incAp=true writes [ap+1] = [ap-3]*[ap+0], then ap = ap+1.
    // Now prod is at [ap+0], and [ap-4] is F_42!
    // Advance ap past prod: copy [ap+0] to [ap+1] or assert [ap+0] == 1 directly with ap_same?
    // Let's assert [ap+0] == 1 with incAp=true (writes/verifies [ap+0] == 1, ap++)
    a.emitAssignImm(0, FELT_ONE, true); // verifies [ap-0]==1 and advances ap past prod!
    // Leave F_42 at [ap-1] as final result by copying [ap-5] to [ap+0]:
    a.emitCopy(0, REG_AP, -5, OP1_AP, true);

    CairoProgram p;
    p.words = a.words;
    p.immData = a.imms;
    p.isImm = a.isImm;
    p.len = a.len;
    p.startPc = 0;
    p.haltPc = a.len;
    p.hints = a.hints;
    p.nHints = a.nHints;
    p.expectedResult = 267914296UL; // F_42
    return p;
}

/// Build Program 2: Recursive CALL/RET Factorial(18) + Hint Inverse Verification
CairoProgram buildFactorialCallProgram() {
    Asm a;
    a.initAsm(128, 8);

    // main:
    //   [ap] = 18 (arg n)
    //   call fact
    //   hint inv of [ap-1] at [ap+0]
    //   [ap+1] = [ap-1] * [ap+0], assert == 1
    //   copy result [ap-1] to top
    //   jmp halt
    a.emitAssignImm(0, feltFromU64(18), true); // [ap]=18, ap++
    uint callSite = a.len;
    a.emitCallRelImm(0); // placeholder relOff, patched after factPc
    uint afterCall = a.len;
    // result of fact(18) is at [ap-1]
    a.addHint(afterCall, HINT_INV_AT_AP, 0, -1);
    a.emitMul(1, REG_AP, -1, REG_AP, 0, OP1_AP, true); // [ap+1] = fact*inv, ap++
    a.emitAssignImm(0, FELT_ONE, true);                // verify [ap+0]==1, ap++
    a.emitCopy(0, REG_AP, -3, OP1_AP, true);           // [ap] = fact(18), ap++
    uint jmpHalt = a.len;
    a.emitJmpRelImm(0); // patched to haltPc

    // fact(n): arg n is at [fp - 3]
    // if n == 0 return 1; else return n * fact(n - 1)
    uint factPc = a.len;
    // Patch main's call offset:
    a.imms[callSite + 1] = feltFromI64(cast(long)factPc - cast(long)callSite);

    // [fp - 3] != 0 -> jump to recBranch
    uint jnzRec = a.len;
    a.emitJnzImm(-3, REG_FP, 0); // patched to recBranch
    // Base case: n == 0 -> [ap] = 1, ap++, ret
    a.emitAssignImm(0, FELT_ONE, true);
    a.emitRet();

    // recBranch:
    uint recBranch = a.len;
    a.imms[jnzRec + 1] = feltFromI64(cast(long)recBranch - cast(long)jnzRec);
    // [ap] = [fp - 3] + (-1); ap++
    a.emitAddImm(0, REG_AP, -3, REG_FP, feltFromI64(-1), true);
    // call fact
    uint recCall = a.len;
    a.emitCallRelImm(cast(long)factPc - cast(long)recCall);
    // Return value of fact(n-1) is at [ap - 1].
    // [ap] = [fp - 3] * [ap - 1]; ap++
    a.emitMul(0, REG_AP, -3, REG_FP, -1, OP1_AP, true);
    a.emitRet();

    uint haltPc = a.len;
    a.imms[jmpHalt + 1] = feltFromI64(cast(long)haltPc - cast(long)jmpHalt);

    CairoProgram p;
    p.words = a.words;
    p.immData = a.imms;
    p.isImm = a.isImm;
    p.len = a.len;
    p.startPc = 0;
    p.haltPc = haltPc;
    p.hints = a.hints;
    p.nHints = a.nHints;
    p.expectedResult = 6402373705728000UL; // 18!
    return p;
}

/// Build Program 3: Non-deterministic Hint Holes (Tonelli-Shanks Sqrt + DivMod + Range-Check)
CairoProgram buildHintVerifyProgram() {
    Asm a;
    a.initAsm(256, 32);

    // Run 8 iterations of algebraic witness verification:
    // For k = 1..8:
    //   1) Compute x = k * 1337 + 42, target = x * x (guaranteed QR mod P)
    //      Hint fills [ap] = sqrt(target); ASSERT_EQ([ap]*[ap], target)
    //   2) Compute n = k * 100003 + 7919, d = k * 17 + 5
    //      Hint fills [ap] = q, [ap+1] = r; ASSERT_EQ(q * d + r, n)
    //   3) Accumulate checksum sum += q + r + root
    a.emitAssignImm(0, feltFromU64(0), true); // [ap-1] = accumulator = 0

    foreach (k; 1 .. 9) {
        ulong x = cast(ulong)k * 1337UL + 42UL;
        ulong target = x * x;
        ulong n = cast(ulong)k * 100003UL + 7919UL;
        ulong d = cast(ulong)k * 17UL + 5UL;

        // Push target at [ap]
        a.emitAssignImm(0, feltFromU64(target), true); // [ap-1]=target, [ap-2]=acc
        // Hint sqrt([ap-1]) -> [ap+0]
        a.addHint(a.len, HINT_SQRT_AT_AP, 0, -1);
        // [ap+1] = [ap+0] * [ap+0]; ap++ -> [ap+0] is root^2, [ap-1] is root, [ap-2] is target
        a.emitMul(1, REG_AP, 0, REG_AP, 0, OP1_AP, true);
        // Assert [ap+0] == [ap-2] (via copy target into [ap+0] with incAp=true)
        a.emitCopy(0, REG_AP, -2, OP1_AP, true);
        // Now [ap-2] is root, [ap-4] is acc. Save acc+root at [ap], ap++
        a.emitAdd(0, REG_AP, -4, REG_AP, -2, OP1_AP, true);

        // Push n, d
        a.emitAssignImm(0, feltFromU64(n), true); // [ap-1]=n
        a.emitAssignImm(0, feltFromU64(d), true); // [ap-1]=d, [ap-2]=n, [ap-3]=acc'
        // Hint divmod(n, d) -> [ap+0]=q, [ap+1]=r
        a.addHint(a.len, HINT_DIVMOD_AT_AP, 0, -2, -1);
        // [ap+2] = q * d = [ap+0] * [ap-1]; ap++ -> now [ap+1] is q*d, [ap+0] is r, [ap-1] is q, [ap-2] is d, [ap-3] is n
        a.emitMul(2, REG_AP, 0, REG_AP, -1, OP1_AP, true);
        // [ap+2] = (q*d) + r = [ap+1] + [ap+0]; ap++ -> now [ap+1] is q*d+r, [ap-4] is n
        a.emitAdd(2, REG_AP, 1, REG_AP, 0, OP1_AP, true);
        // Advance ap to [ap+1] by asserting [ap+1] == [ap-4] (n)
        a.emitCopy(1, REG_AP, -4, OP1_AP, true); // checks [ap+1]==n, ap++ -> [ap-2]=r, [ap-3]=q, [ap-6]=acc'
        // acc'' = acc' + q
        a.emitAdd(1, REG_AP, -6, REG_AP, -3, OP1_AP, true);
        // acc''' = acc'' + r -> [ap+0] = [ap-0]? wait: prev emitAdd(1, ..., true) wrote [ap+1], ap++, so acc'' is at [ap+0], r was at [ap-2] -> now [ap-3]
        a.emitAdd(1, REG_AP, 0, REG_AP, -3, OP1_AP, true);
        // Now acc''' is at [ap+0]; advance ap by copying [ap+0] to [ap+1]? Wait: [ap-1] needs to be acc''' for next iter!
        // With dstOff=1, incAp=true: [ap+1] is written, then ap++ so [ap+0] holds acc''', [ap-1] does not!
        // Copy [ap+0] to [ap+1] with incAp=false, or copy [ap+0] to [ap+0] with incAp=true!
        a.emitCopy(0, REG_AP, 0, OP1_AP, true); // [ap+0] == [ap+0], ap++ -> now [ap-1] = acc'''!
    }

    CairoProgram p;
    p.words = a.words;
    p.immData = a.imms;
    p.isImm = a.isImm;
    p.len = a.len;
    p.startPc = 0;
    p.haltPc = a.len;
    p.hints = a.hints;
    p.nHints = a.nHints;
    // Expected sum of k=1..8 of (x_k + n_k/d_k + n_k%d_k):
    ulong exp = 0;
    foreach (k; 1 .. 9) {
        ulong x = cast(ulong)k * 1337UL + 42UL;
        ulong n = cast(ulong)k * 100003UL + 7919UL;
        ulong d = cast(ulong)k * 17UL + 5UL;
        exp += x + (n / d) + (n % d);
    }
    p.expectedResult = exp;
    return p;
}

/// Build Program 4: Large 252-bit Prime-Field Horner Polynomial Evaluation over P
CairoProgram buildPolyHornerProgram() {
    Asm a;
    a.initAsm(256, 4);

    // Evaluate degree-24 polynomial over F_P with coefficients wrapping around P!
    // x = 0x123456789ABCDEF1 mod P, coeffs c_i = (-1)^i * (i * 0x1000000000000003 + 7) mod P
    Felt x = Felt([0x123456789ABCDEF1UL, 0x00000000CAFEBABEUL, 0x00000000DEADBEEFUL, 0x0100000000000003UL]);
    // Push x at [fp + 0] (initial ap == fp)
    a.emitAssignImm(0, x, true); // [fp+0] = x, ap = fp + 1

    Felt c24 = feltFromU64(24UL * 0x1000000000000003UL + 7UL);
    a.emitAssignImm(0, c24, true); // [ap-1] = acc = c_24

    Felt refAcc = c24;
    for (int i = 23; i >= 0; i--) {
        ulong mag = cast(ulong)i * 0x1000000000000003UL + 7UL;
        Felt ci = ((i & 1) != 0) ? feltNeg(feltFromU64(mag)) : feltFromU64(mag);
        refAcc = feltAdd(feltMul(refAcc, x), ci);

        // [ap] = acc * x; ap++
        a.emitMul(0, REG_AP, -1, REG_AP, 0, OP1_FP, true);
        // [ap] = [ap-1] + ci; ap++
        a.emitAddImm(0, REG_AP, -1, REG_AP, ci, true);
    }

    CairoProgram p;
    p.words = a.words;
    p.immData = a.imms;
    p.isImm = a.isImm;
    p.len = a.len;
    p.startPc = 0;
    p.haltPc = a.len;
    p.hints = a.hints;
    p.nHints = a.nHints;
    p.expectedResult = refAcc.d[0];
    return p;
}
