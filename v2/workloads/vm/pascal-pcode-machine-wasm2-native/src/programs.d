module programs;

import pcode;
import machine;

@nogc nothrow:

private ulong fnv64(ulong h, ulong v) {
    for (int i = 0; i < 8; i++) {
        h ^= (v & 0xff);
        h *= 1099511628211UL;
        v >>= 8;
    }
    return h;
}

// Program 1: 4-level lexically nested Pascal QuickSort
// Main (depth 0): locals [5]=swapCount, [6]=cmpCount, [7..38]=A[0..31]
//   QuickSort(lo, hi) (depth 1): args [-2]=lo, [-1]=hi, local [5]=p
//     Partition(lo, hi) (depth 2): args [-2]=lo, [-1]=hi, locals [5]=pivot, [6]=i, [7]=j
//       SwapElem(i, j) (depth 3): args [-2]=i, [-1]=j, local [5]=tmp
ulong runNestedQuickSort(ref PCodeVM vm, int seed) {
    vm.reset();
    enum int N = 32;
    enum int OFF_SWAP = FRAME_HDR + 0;
    enum int OFF_CMP  = FRAME_HDR + 1;
    enum int OFF_ARR  = FRAME_HDR + 2;

    int jMain = vm.emit(PCodeOp.JMP, 0, 0);

    // SwapElem(i, j) at depth 3 (accesses Main at l=3)
    int fnSwap = vm.codeLen;
    vm.emit(PCodeOp.INT, 0, FRAME_HDR + 1); // local [5]=tmp
    // tmp = A[i]
    vm.emit(PCodeOp.LOD, 0, -2);
    vm.emit(PCodeOp.LDX, 3, OFF_ARR);
    vm.emit(PCodeOp.STO, 0, FRAME_HDR);
    // A[i] = A[j]
    vm.emit(PCodeOp.LOD, 0, -2);
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.LDX, 3, OFF_ARR);
    vm.emit(PCodeOp.STX, 3, OFF_ARR);
    // A[j] = tmp
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR);
    vm.emit(PCodeOp.STX, 3, OFF_ARR);
    // swapCount++
    vm.emit(PCodeOp.LOD, 3, OFF_SWAP);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.STO, 3, OFF_SWAP);
    vm.emit(PCodeOp.OPR, 2, OprSub.RET);

    // Partition(lo, hi) at depth 2 (accesses Main at l=2, calls SwapElem at l=0)
    int fnPart = vm.codeLen;
    vm.emit(PCodeOp.INT, 0, FRAME_HDR + 3); // [5]=pivot, [6]=i, [7]=j
    // pivot = A[hi]
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.LDX, 2, OFF_ARR);
    vm.emit(PCodeOp.STO, 0, FRAME_HDR + 0);
    // i = lo - 1
    vm.emit(PCodeOp.LOD, 0, -2);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.SUB);
    vm.emit(PCodeOp.STO, 0, FRAME_HDR + 1);
    // j = lo
    vm.emit(PCodeOp.LOD, 0, -2);
    vm.emit(PCodeOp.STO, 0, FRAME_HDR + 2);

    int partLoop = vm.codeLen;
    // if j >= hi break
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR + 2);
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.OPR, 0, OprSub.LT);
    int jPartDone = vm.emit(PCodeOp.JPC, 0, 0);

    // cmpCount++
    vm.emit(PCodeOp.LOD, 2, OFF_CMP);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.STO, 2, OFF_CMP);

    // if A[j] <= pivot
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR + 2);
    vm.emit(PCodeOp.LDX, 2, OFF_ARR);
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR + 0);
    vm.emit(PCodeOp.OPR, 0, OprSub.LE);
    int jSkipSwap = vm.emit(PCodeOp.JPC, 0, 0);
    // i = i + 1; SwapElem(i, j)
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR + 1);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.STO, 0, FRAME_HDR + 1);
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR + 1);
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR + 2);
    vm.emit(PCodeOp.CAL, 0, fnSwap);

    int afterIf = vm.codeLen;
    vm.patchAddr(jSkipSwap, afterIf);
    // j = j + 1
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR + 2);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.STO, 0, FRAME_HDR + 2);
    vm.emit(PCodeOp.JMP, 0, partLoop);

    int partDone = vm.codeLen;
    vm.patchAddr(jPartDone, partDone);
    // SwapElem(i + 1, hi)
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR + 1);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.CAL, 0, fnSwap);
    // return i + 1
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR + 1);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.OPR, 2, OprSub.RETV);

    // QuickSort(lo, hi) at depth 1 (calls Partition at l=0, calls self at l=1)
    int fnQs = vm.codeLen;
    vm.emit(PCodeOp.INT, 0, FRAME_HDR + 1); // [5]=p
    vm.emit(PCodeOp.LOD, 0, -2);
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.OPR, 0, OprSub.LT);
    int jQsRet = vm.emit(PCodeOp.JPC, 0, 0);

    vm.emit(PCodeOp.LOD, 0, -2);
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.CAL, 0, fnPart);
    vm.emit(PCodeOp.STO, 0, FRAME_HDR + 0);

    // QuickSort(lo, p - 1) [recursive call at l=1!]
    vm.emit(PCodeOp.LOD, 0, -2);
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR + 0);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.SUB);
    vm.emit(PCodeOp.CAL, 1, fnQs);

    // QuickSort(p + 1, hi) [recursive call at l=1!]
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR + 0);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.CAL, 1, fnQs);

    int qsDone = vm.codeLen;
    vm.patchAddr(jQsRet, qsDone);
    vm.emit(PCodeOp.OPR, 2, OprSub.RET);

    // Main (depth 0)
    int mainStart = vm.codeLen;
    vm.patchAddr(jMain, mainStart);
    vm.emit(PCodeOp.INT, 0, OFF_ARR + N);
    // Populate A[0..31] deterministically
    for (int i = 0; i < N; i++) {
        int val = ((i * 73 + seed * 19 + 41) % 97) - 30;
        vm.emit(PCodeOp.LIT, 0, i);
        vm.emit(PCodeOp.LIT, 0, val);
        vm.emit(PCodeOp.STX, 0, OFF_ARR);
    }
    vm.emit(PCodeOp.LIT, 0, 0);
    vm.emit(PCodeOp.LIT, 0, N - 1);
    vm.emit(PCodeOp.CAL, 0, fnQs);
    vm.emit(PCodeOp.OPR, 0, OprSub.RET);

    vm.run(0);
    if (vm.trapped != 0) return 0UL;

    // Verify sorted invariant!
    ulong h = 14695981039346656037UL;
    for (int i = 1; i < N; i++) {
        if (vm.stack[OFF_ARR + i - 1] > vm.stack[OFF_ARR + i]) return 0UL;
    }
    for (int i = 0; i < N; i++) {
        h = fnv64(h, cast(ulong) vm.stack[OFF_ARR + i]);
    }
    h = fnv64(h, cast(ulong) vm.stack[OFF_SWAP]);
    h = fnv64(h, cast(ulong) vm.stack[OFF_CMP]);
    h = fnv64(h, vm.steps);
    h = fnv64(h, vm.staticHops);
    return h;
}

// Program 2: Nested Ackermann + McCarthy91 + var-parameter accumulator (LDA/LDI/STI)
// Main (depth 0): [5]=totalAcc, [6]=callCount
//   Solver (depth 1):
//     AddVar(addr, delta) (depth 2): [-2]=addr, [-1]=delta
//     Ack(m, n) (depth 2): [-2]=m, [-1]=n
//     Mc91(n) (depth 2): [-1]=n
ulong runAckAndMcCarthy(ref PCodeVM vm) {
    vm.reset();
    enum int OFF_ACC = FRAME_HDR + 0;
    enum int OFF_CNT = FRAME_HDR + 1;

    int jMain = vm.emit(PCodeOp.JMP, 0, 0);

    // AddVar(addr, delta) at depth 2
    int fnAddVar = vm.codeLen;
    vm.emit(PCodeOp.INT, 0, FRAME_HDR);
    vm.emit(PCodeOp.LOD, 0, -2); // addr
    vm.emit(PCodeOp.DUP, 0, 0);
    vm.emit(PCodeOp.LDI, 0, 0);  // *addr
    vm.emit(PCodeOp.LOD, 0, -1); // delta
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.STI, 0, 0);  // *addr = *addr + delta
    vm.emit(PCodeOp.OPR, 2, OprSub.RET);

    // Ack(m, n) at depth 2 (nested inside Solver at depth 1)
    int fnAck = vm.codeLen;
    vm.emit(PCodeOp.INT, 0, FRAME_HDR);
    // callCount++ (Main at l=2)
    vm.emit(PCodeOp.LOD, 2, OFF_CNT);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.STO, 2, OFF_CNT);

    // if m == 0 return n + 1
    vm.emit(PCodeOp.LOD, 0, -2);
    vm.emit(PCodeOp.LIT, 0, 0);
    vm.emit(PCodeOp.OPR, 0, OprSub.EQ);
    int jNotM0 = vm.emit(PCodeOp.JPC, 0, 0);
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.OPR, 2, OprSub.RETV);

    int ackNotM0 = vm.codeLen;
    vm.patchAddr(jNotM0, ackNotM0);
    // if n == 0 return Ack(m - 1, 1)
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.LIT, 0, 0);
    vm.emit(PCodeOp.OPR, 0, OprSub.EQ);
    int jNotN0 = vm.emit(PCodeOp.JPC, 0, 0);
    vm.emit(PCodeOp.LOD, 0, -2);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.SUB);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.CAL, 1, fnAck);
    vm.emit(PCodeOp.OPR, 2, OprSub.RETV);

    int ackElse = vm.codeLen;
    vm.patchAddr(jNotN0, ackElse);
    // return Ack(m - 1, Ack(m, n - 1))
    vm.emit(PCodeOp.LOD, 0, -2);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.SUB);
    vm.emit(PCodeOp.LOD, 0, -2);
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.SUB);
    vm.emit(PCodeOp.CAL, 1, fnAck);
    vm.emit(PCodeOp.CAL, 1, fnAck);
    vm.emit(PCodeOp.OPR, 2, OprSub.RETV);

    // Mc91(n) at depth 2
    int fnMc91 = vm.codeLen;
    vm.emit(PCodeOp.INT, 0, FRAME_HDR);
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.LIT, 0, 100);
    vm.emit(PCodeOp.OPR, 0, OprSub.GT);
    int jMcLe = vm.emit(PCodeOp.JPC, 0, 0);
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.LIT, 0, 10);
    vm.emit(PCodeOp.OPR, 0, OprSub.SUB);
    vm.emit(PCodeOp.OPR, 1, OprSub.RETV);

    int mcElse = vm.codeLen;
    vm.patchAddr(jMcLe, mcElse);
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.LIT, 0, 11);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.CAL, 1, fnMc91);
    vm.emit(PCodeOp.CAL, 1, fnMc91);
    vm.emit(PCodeOp.OPR, 1, OprSub.RETV);

    // Solver() at depth 1
    int fnSolver = vm.codeLen;
    vm.emit(PCodeOp.INT, 0, FRAME_HDR + 2); // [5]=r1, [6]=r2
    // r1 = Ack(3, 4) -> 125
    vm.emit(PCodeOp.LIT, 0, 3);
    vm.emit(PCodeOp.LIT, 0, 4);
    vm.emit(PCodeOp.CAL, 0, fnAck);
    vm.emit(PCodeOp.STO, 0, FRAME_HDR + 0);
    // AddVar(&Main.totalAcc, r1)
    vm.emit(PCodeOp.LDA, 1, OFF_ACC);
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR + 0);
    vm.emit(PCodeOp.CAL, 0, fnAddVar);
    // r2 = Mc91(87) + Mc91(105) -> 91 + 95 = 186
    vm.emit(PCodeOp.LIT, 0, 87);
    vm.emit(PCodeOp.CAL, 0, fnMc91);
    vm.emit(PCodeOp.LIT, 0, 105);
    vm.emit(PCodeOp.CAL, 0, fnMc91);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.STO, 0, FRAME_HDR + 1);
    // AddVar(&Main.totalAcc, r2)
    vm.emit(PCodeOp.LDA, 1, OFF_ACC);
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR + 1);
    vm.emit(PCodeOp.CAL, 0, fnAddVar);
    vm.emit(PCodeOp.OPR, 0, OprSub.RET);

    int mainStart = vm.codeLen;
    vm.patchAddr(jMain, mainStart);
    vm.emit(PCodeOp.INT, 0, FRAME_HDR + 2);
    vm.emit(PCodeOp.CAL, 0, fnSolver);
    vm.emit(PCodeOp.OPR, 0, OprSub.RET);

    vm.run(0);
    if (vm.trapped != 0) return 0UL;
    // Expected totalAcc = 125 + 91 + 95 = 311
    if (vm.stack[OFF_ACC] != 311) return 0UL;

    ulong h = 0x517CC1B727220A95UL;
    h = fnv64(h, cast(ulong) vm.stack[OFF_ACC]);
    h = fnv64(h, cast(ulong) vm.stack[OFF_CNT]);
    h = fnv64(h, vm.steps);
    h = fnv64(h, vm.staticHops);
    return h;
}

// Program 3: Lexically nested Sieve of Eratosthenes up to 120
// Main (depth 0): [5]=primeCount, [6]=primeSum, [7..127]=isComp[0..120]
ulong runNestedSieve(ref PCodeVM vm) {
    vm.reset();
    enum int LIMIT = 120;
    enum int OFF_PCNT = FRAME_HDR + 0;
    enum int OFF_PSUM = FRAME_HDR + 1;
    enum int OFF_COMP = FRAME_HDR + 2;

    int jMain = vm.emit(PCodeOp.JMP, 0, 0);

    // MarkMultiples(p) at depth 2: [5]=m
    int fnMark = vm.codeLen;
    vm.emit(PCodeOp.INT, 0, FRAME_HDR + 1);
    // m = p * p
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.DUP, 0, 0);
    vm.emit(PCodeOp.OPR, 0, OprSub.MUL);
    vm.emit(PCodeOp.STO, 0, FRAME_HDR);

    int mLoop = vm.codeLen;
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR);
    vm.emit(PCodeOp.LIT, 0, LIMIT);
    vm.emit(PCodeOp.OPR, 0, OprSub.LE);
    int jMDone = vm.emit(PCodeOp.JPC, 0, 0);
    // isComp[m] = 1 (Main at l=2)
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.STX, 2, OFF_COMP);
    // m = m + p
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR);
    vm.emit(PCodeOp.LOD, 0, -1);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.STO, 0, FRAME_HDR);
    vm.emit(PCodeOp.JMP, 0, mLoop);

    int mDone = vm.codeLen;
    vm.patchAddr(jMDone, mDone);
    vm.emit(PCodeOp.OPR, 1, OprSub.RET);

    // RunSieve() at depth 1: [5]=p
    int fnSieve = vm.codeLen;
    vm.emit(PCodeOp.INT, 0, FRAME_HDR + 1);
    vm.emit(PCodeOp.LIT, 0, 2);
    vm.emit(PCodeOp.STO, 0, FRAME_HDR);

    int sLoop = vm.codeLen;
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR);
    vm.emit(PCodeOp.DUP, 0, 0);
    vm.emit(PCodeOp.OPR, 0, OprSub.MUL);
    vm.emit(PCodeOp.LIT, 0, LIMIT);
    vm.emit(PCodeOp.OPR, 0, OprSub.LE);
    int jSDone = vm.emit(PCodeOp.JPC, 0, 0);

    // if isComp[p] == 0: MarkMultiples(p)
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR);
    vm.emit(PCodeOp.LDX, 1, OFF_COMP);
    vm.emit(PCodeOp.LIT, 0, 0);
    vm.emit(PCodeOp.OPR, 0, OprSub.EQ);
    int jSkipM = vm.emit(PCodeOp.JPC, 0, 0);
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR);
    vm.emit(PCodeOp.CAL, 0, fnMark);

    int sNext = vm.codeLen;
    vm.patchAddr(jSkipM, sNext);
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.STO, 0, FRAME_HDR);
    vm.emit(PCodeOp.JMP, 0, sLoop);

    int sDone = vm.codeLen;
    vm.patchAddr(jSDone, sDone);

    // Count and sum primes 2..LIMIT
    vm.emit(PCodeOp.LIT, 0, 2);
    vm.emit(PCodeOp.STO, 0, FRAME_HDR);
    int cLoop = vm.codeLen;
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR);
    vm.emit(PCodeOp.LIT, 0, LIMIT);
    vm.emit(PCodeOp.OPR, 0, OprSub.LE);
    int jCDone = vm.emit(PCodeOp.JPC, 0, 0);

    vm.emit(PCodeOp.LOD, 0, FRAME_HDR);
    vm.emit(PCodeOp.LDX, 1, OFF_COMP);
    vm.emit(PCodeOp.LIT, 0, 0);
    vm.emit(PCodeOp.OPR, 0, OprSub.EQ);
    int jSkipC = vm.emit(PCodeOp.JPC, 0, 0);

    vm.emit(PCodeOp.LOD, 1, OFF_PCNT);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.STO, 1, OFF_PCNT);

    vm.emit(PCodeOp.LOD, 1, OFF_PSUM);
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.STO, 1, OFF_PSUM);

    int cNext = vm.codeLen;
    vm.patchAddr(jSkipC, cNext);
    vm.emit(PCodeOp.LOD, 0, FRAME_HDR);
    vm.emit(PCodeOp.LIT, 0, 1);
    vm.emit(PCodeOp.OPR, 0, OprSub.ADD);
    vm.emit(PCodeOp.STO, 0, FRAME_HDR);
    vm.emit(PCodeOp.JMP, 0, cLoop);

    int cDone = vm.codeLen;
    vm.patchAddr(jCDone, cDone);
    vm.emit(PCodeOp.OPR, 0, OprSub.RET);

    int mainStart = vm.codeLen;
    vm.patchAddr(jMain, mainStart);
    vm.emit(PCodeOp.INT, 0, OFF_COMP + LIMIT + 1);
    vm.emit(PCodeOp.CAL, 0, fnSieve);
    vm.emit(PCodeOp.OPR, 0, OprSub.RET);

    vm.run(0);
    if (vm.trapped != 0) return 0UL;
    // Primes <= 120: 30 primes, sum = 1593
    if (vm.stack[OFF_PCNT] != 30 || vm.stack[OFF_PSUM] != 1593) return 0UL;

    ulong h = 0x243F6A8885A308D3UL;
    h = fnv64(h, cast(ulong) vm.stack[OFF_PCNT]);
    h = fnv64(h, cast(ulong) vm.stack[OFF_PSUM]);
    h = fnv64(h, vm.steps);
    h = fnv64(h, vm.staticHops);
    return h;
}
