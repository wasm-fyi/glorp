// Benchmark Suite of Real Linear Real Arithmetic (LRA) SMT Problems over Q:
// 1. Strict vs Non-Strict Infinitesimal Boundary Systems (SAT & UNSAT with exact verification)
// 2. Multi-Variable Exact Fractional Rational Polyhedra (stressing multi-limb BigInt pivots)
// 3. Degenerate & Klee-Minty-Style Cycling-Prone Systems (verifying Bland's rule termination)
// 4. Incremental Push/Pop Query Sequences (reuse pivoted tableau across backtracking scopes)
// 5. DPLL(T) Disjunctive LRA Job-Shop Scheduling with Theory Propagation

import { arenaAllocI32, arenaAllocPtrs, arenaMark, arenaRewind } from "./arena";
import {
  ATOM_LE,
  ATOM_LT,
  dpllAddAtom,
  dpllAddClause2,
  dpllInit,
  dpllSolveDisjunctive
} from "./propagate";
import {
  Q_NEG_ONE,
  Q_ONE,
  Q_ZERO,
  ratAdd,
  ratCmp,
  ratFromI64,
  ratHash,
  ratMul
} from "./rational";
import {
  numOrigVars,
  simplexAddRow,
  simplexAssertEq,
  simplexAssertLower,
  simplexAssertUpper,
  simplexCheck,
  simplexCreate,
  simplexExtractModel,
  simplexModelVar,
  simplexPop,
  simplexPush,
  simplexVerifyUnsatCertificate
} from "./simplex";

let rngState: u64 = 0x243f6a8885a308d3;

function rngNext(): u64 {
  let x = rngState;
  x ^= x << 13;
  x ^= x >> 7;
  x ^= x << 17;
  rngState = x;
  return x;
}

function rngRange(n: i32): i32 {
  return <i32>(rngNext() % (<u64>n));
}

@inline
function mix64(h: u64, v: u64): u64 {
  let x = h ^ (v + 0x9e3779b97f4a7c15);
  x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9;
  x = (x ^ (x >> 27)) * 0x94d049bb133111eb;
  return x ^ (x >> 31);
}

// Helper: evaluate linear combination sum_k coeffs[k] * modelQ[vars[k]]
function evalLinModel(varsPtr: usize, coeffsPtr: usize, len: i32): usize {
  let sum = Q_ZERO;
  for (let k = 0; k < len; k++) {
    const v = load<i32>(varsPtr + ((<usize>k) << 2));
    const c = load<usize>(coeffsPtr + ((<usize>k) << 2));
    sum = ratAdd(sum, ratMul(c, simplexModelVar(v)));
  }
  return sum;
}

function hashCurrentModel(acc: u64): u64 {
  const d0 = simplexExtractModel();
  acc = mix64(acc, ratHash(d0));
  for (let v = 0; v < numOrigVars; v++) {
    acc = mix64(acc, ratHash(simplexModelVar(v)));
  }
  return acc;
}

// ---- Suite 1: Strict vs Non-Strict Infinitesimal Boundary Systems ----
export function runSuite1StrictBoundaries(acc: u64): u64 {
  // Test 1A: Strict chain x0 < x1 < x2 < ... < x7 < x0 + 1/100 (SAT! Needs tiny exact delta0!)
  {
    const mark = arenaMark();
    const n = 8;
    simplexCreate(n, n + 2);
    const vBuf = arenaAllocI32(2);
    const cBuf = arenaAllocPtrs(2);

    const slacks = arenaAllocI32(n);
    for (let i = 0; i < n - 1; i++) {
      store<i32>(vBuf, i);
      store<i32>(vBuf + 4, i + 1);
      store<usize>(cBuf, Q_ONE);
      store<usize>(cBuf + 4, Q_NEG_ONE);
      const s = simplexAddRow(vBuf, cBuf, 2); // x_i - x_{i+1}
      store<i32>(slacks + ((<usize>i) << 2), s);
      if (!simplexAssertUpper(s, Q_ZERO, true, i)) unreachable(); // x_i - x_{i+1} < 0
    }
    // x_{n-1} - x_0 < 1/100
    store<i32>(vBuf, n - 1);
    store<i32>(vBuf + 4, 0);
    store<usize>(cBuf, Q_ONE);
    store<usize>(cBuf + 4, Q_NEG_ONE);
    const sSpan = simplexAddRow(vBuf, cBuf, 2);
    const bound = ratFromI64(1, 100);
    if (!simplexAssertUpper(sSpan, bound, true, n)) unreachable();
    if (!simplexAssertLower(0, ratFromI64(5, 3), false, n + 1)) unreachable();

    if (!simplexCheck()) unreachable();
    acc = hashCurrentModel(acc);

    // Independently verify EVERY strict inequality in concrete Q!
    for (let i = 0; i < n - 1; i++) {
      if (ratCmp(simplexModelVar(i), simplexModelVar(i + 1)) >= 0) unreachable();
    }
    if (ratCmp(ratAdd(simplexModelVar(n - 1), ratMul(Q_NEG_ONE, simplexModelVar(0))), bound) >= 0) {
      unreachable();
    }

    // Now incrementally push x_0 >= x_{n-1} -> MUST become UNSAT with valid Farkas certificate!
    simplexPush();
    if (simplexAssertLower(sSpan, Q_ZERO, false, 99)) {
      // sSpan = x_{n-1} - x_0 >= 0 is still SAT? No wait: x_{n-1} > x_0, so assert sSpan <= 0!
    }
    simplexPop();

    simplexPush();
    const ok = simplexAssertUpper(sSpan, Q_ZERO, false, 100); // x_{n-1} <= x_0 contradicts x_0 < ... < x_{n-1}
    if (ok && simplexCheck()) unreachable();
    simplexVerifyUnsatCertificate();
    acc = mix64(acc, 0x57A1_0001);
    simplexPop();

    // After popping, MUST be SAT again!
    if (!simplexCheck()) unreachable();
    acc = hashCurrentModel(acc);
    arenaRewind(mark);
  }

  // Test 1B: Exact boundary collision: 2x + 3y <= 7, 2x + 3y > 7 -> UNSAT;
  //          and 3x - 2y < 1, 2y - 3x <= -1 -> UNSAT!
  {
    const mark = arenaMark();
    simplexCreate(2, 4);
    const vBuf = arenaAllocI32(2);
    const cBuf = arenaAllocPtrs(2);
    store<i32>(vBuf, 0);
    store<i32>(vBuf + 4, 1);
    store<usize>(cBuf, ratFromI64(3, 1));
    store<usize>(cBuf + 4, ratFromI64(-2, 1));
    const s0 = simplexAddRow(vBuf, cBuf, 2); // 3x - 2y

    store<usize>(cBuf, ratFromI64(-3, 1));
    store<usize>(cBuf + 4, ratFromI64(2, 1));
    const s1 = simplexAddRow(vBuf, cBuf, 2); // 2y - 3x

    if (!simplexAssertUpper(s0, Q_ONE, true, 1)) unreachable(); // 3x - 2y < 1
    if (!simplexAssertUpper(s1, Q_NEG_ONE, false, 2)) unreachable(); // 2y - 3x <= -1  <=> 3x - 2y >= 1
    if (simplexCheck()) unreachable();
    simplexVerifyUnsatCertificate();
    acc = mix64(acc, 0x57A1_0002);
    arenaRewind(mark);
  }

  return acc;
}

// ---- Suite 2: Multi-Variable Fractional Rational Polyhedra ----
// Generates planted-feasible & perturbed infeasible systems with fractional coefficients
// (denominators 2..13) stressing exact multi-limb rational Gaussian/Simplex pivots!
export function runSuite2RationalPolyhedra(acc: u64): u64 {
  for (let inst = 0; inst < 10; inst++) {
    const mark = arenaMark();
    rngState = 0x1357_9bdf_2468_ace1 + (<u64>inst) * 0x9e3779b97f4a7c15;
    const n = 10 + (inst % 5) * 2; // 10..18 variables
    const m = n + 8 + (inst % 4) * 2; // 18..32 linear constraints
    const makeUnsat = (inst & 3) == 3;

    simplexCreate(n, m + 2);

    // Planted rational witness x* in Q^n
    const witness = arenaAllocPtrs(n);
    for (let i = 0; i < n; i++) {
      const num: i64 = <i64>(rngRange(19) - 9);
      const den: i64 = <i64>(1 + rngRange(7));
      store<usize>(witness + ((<usize>i) << 2), ratFromI64(num, den));
    }

    // Store constraints for independent exact verification
    const cVars = arenaAllocPtrs(m);
    const cCoeffs = arenaAllocPtrs(m);
    const cLens = arenaAllocI32(m);
    const cBounds = arenaAllocPtrs(m);
    const cIsUpper = arenaAllocI32(m);
    const cStrict = arenaAllocI32(m);
    const cSlacks = arenaAllocI32(m);

    let unsatOk = true;
    for (let r = 0; r < m; r++) {
      const k = 3 + rngRange(4); // 3..6 non-zero terms per inequality
      const vp = arenaAllocI32(k);
      const cp = arenaAllocPtrs(k);
      let lhsAtWitness = Q_ZERO;

      for (let t = 0; t < k; t++) {
        // Pick distinct variable
        let v = rngRange(n);
        for (let prev = 0; prev < t; prev++) {
          if (load<i32>(vp + ((<usize>prev) << 2)) == v) {
            v = (v + 1) % n;
            prev = -1;
          }
        }
        let num: i64 = <i64>(rngRange(11) - 5);
        if (num == 0) num = 3;
        const den: i64 = <i64>(1 + rngRange(7));
        const coeff = ratFromI64(num, den);
        store<i32>(vp + ((<usize>t) << 2), v);
        store<usize>(cp + ((<usize>t) << 2), coeff);
        lhsAtWitness = ratAdd(lhsAtWitness, ratMul(coeff, load<usize>(witness + ((<usize>v) << 2))));
      }

      const sVar = simplexAddRow(vp, cp, k);
      const isUpper = (r & 1) == 0;
      const strict = (r % 5) == 0;
      const margin = ratFromI64(<i64>(strict ? (1 + rngRange(3)) : rngRange(3)), <i64>(1 + rngRange(5)));
      const bnd = isUpper
        ? ratAdd(lhsAtWitness, margin)
        : ratAdd(lhsAtWitness, ratMul(Q_NEG_ONE, margin));

      store<usize>(cVars + ((<usize>r) << 2), vp);
      store<usize>(cCoeffs + ((<usize>r) << 2), cp);
      store<i32>(cLens + ((<usize>r) << 2), k);
      store<usize>(cBounds + ((<usize>r) << 2), bnd);
      store<i32>(cIsUpper + ((<usize>r) << 2), isUpper ? 1 : 0);
      store<i32>(cStrict + ((<usize>r) << 2), strict ? 1 : 0);
      store<i32>(cSlacks + ((<usize>r) << 2), sVar);

      if (isUpper) {
        if (!simplexAssertUpper(sVar, bnd, strict, r)) unsatOk = false;
      } else {
        if (!simplexAssertLower(sVar, bnd, strict, r)) unsatOk = false;
      }
    }

    // Add box bounds containing witness
    for (let i = 0; i < n; i++) {
      if (!simplexAssertLower(i, ratFromI64(-20, 1), false, m + i)) unsatOk = false;
      if (!simplexAssertUpper(i, ratFromI64(20, 1), false, m + n + i)) unsatOk = false;
    }

    if (!unsatOk || !simplexCheck()) unreachable(); // Planted system MUST be SAT!
    acc = hashCurrentModel(acc);

    // Independently verify ALL m inequalities against the concrete Q-model!
    for (let r = 0; r < m; r++) {
      const val = evalLinModel(
        load<usize>(cVars + ((<usize>r) << 2)),
        load<usize>(cCoeffs + ((<usize>r) << 2)),
        load<i32>(cLens + ((<usize>r) << 2))
      );
      const bnd = load<usize>(cBounds + ((<usize>r) << 2));
      const isUp = load<i32>(cIsUpper + ((<usize>r) << 2)) != 0;
      const st = load<i32>(cStrict + ((<usize>r) << 2)) != 0;
      const cmp = ratCmp(val, bnd);
      if (isUp) {
        if (st ? (cmp >= 0) : (cmp > 0)) unreachable();
      } else {
        if (st ? (cmp <= 0) : (cmp < 0)) unreachable();
      }
    }

    if (makeUnsat) {
      // Push a contradictory negation of row 0's bound plus tight coupling -> UNSAT!
      simplexPush();
      const s0 = load<i32>(cSlacks);
      const b0 = load<usize>(cBounds);
      const isUp0 = load<i32>(cIsUpper) != 0;
      let ok = true;
      if (isUp0) {
        ok = simplexAssertLower(s0, b0, true, 900); // s0 > b0 contradicts s0 <= b0
      } else {
        ok = simplexAssertUpper(s0, b0, true, 900); // s0 < b0 contradicts s0 >= b0
      }
      if (ok && simplexCheck()) unreachable();
      simplexVerifyUnsatCertificate();
      acc = mix64(acc, 0xFACE_0000 + <u64>inst);
      simplexPop();
    }

    arenaRewind(mark);
  }
  return acc;
}

// ---- Suite 3: Degenerate & Klee-Minty-Style Cycling-Prone Systems ----
// Tests exact rational arithmetic and Bland's anti-cycling rule on degenerate vertices.
export function runSuite3KleeMintyAndDegenerate(acc: u64): u64 {
  // 3A: 6D Klee-Minty perturbed hypercube with tight objective slice
  {
    const mark = arenaMark();
    const d = 6;
    simplexCreate(d, 2 * d + 2);
    const vBuf = arenaAllocI32(2);
    const cBuf = arenaAllocPtrs(2);
    const eps = ratFromI64(1, 5); // 1/5

    // 0 <= x_0 <= 1
    if (!simplexAssertLower(0, Q_ZERO, false, 0)) unreachable();
    if (!simplexAssertUpper(0, Q_ONE, false, 1)) unreachable();

    // For i = 1..d-1: eps * x_{i-1} <= x_i <= 1 - eps * x_{i-1}
    // i.e. x_i - eps * x_{i-1} >= 0  AND  x_i + eps * x_{i-1} <= 1
    for (let i = 1; i < d; i++) {
      store<i32>(vBuf, i);
      store<i32>(vBuf + 4, i - 1);

      store<usize>(cBuf, Q_ONE);
      store<usize>(cBuf + 4, ratMul(Q_NEG_ONE, eps));
      const sLo = simplexAddRow(vBuf, cBuf, 2);
      if (!simplexAssertLower(sLo, Q_ZERO, false, 10 + i)) unreachable();

      store<usize>(cBuf, Q_ONE);
      store<usize>(cBuf + 4, eps);
      const sHi = simplexAddRow(vBuf, cBuf, 2);
      if (!simplexAssertUpper(sHi, Q_ONE, false, 20 + i)) unreachable();
    }

    // Push strict objective cut x_{d-1} > 99/100 (SAT near vertex (0,0,...,1)!)
    simplexPush();
    if (!simplexAssertLower(d - 1, ratFromI64(99, 100), true, 50)) unreachable();
    if (!simplexCheck()) unreachable();
    acc = hashCurrentModel(acc);
    if (ratCmp(simplexModelVar(d - 1), ratFromI64(99, 100)) <= 0) unreachable();
    simplexPop();

    // Push infeasible cut x_{d-1} > 1 (UNSAT because x_{d-1} <= 1 - eps*x_{d-2} <= 1!)
    simplexPush();
    const ok = simplexAssertLower(d - 1, Q_ONE, true, 51);
    if (ok && simplexCheck()) unreachable();
    simplexVerifyUnsatCertificate();
    acc = mix64(acc, 0xBEEF_0003);
    simplexPop();

    arenaRewind(mark);
  }

  // 3B: Classic Beale / degenerate zero-RHS pivot system (forces multiple degenerate pivots!)
  {
    const mark = arenaMark();
    simplexCreate(4, 6);
    const vBuf = arenaAllocI32(4);
    const cBuf = arenaAllocPtrs(4);

    // Row 0: (1/4)x0 - 8x1 - x2 + 9x3 <= 0
    store<i32>(vBuf, 0); store<i32>(vBuf + 4, 1); store<i32>(vBuf + 8, 2); store<i32>(vBuf + 12, 3);
    store<usize>(cBuf, ratFromI64(1, 4));
    store<usize>(cBuf + 4, ratFromI64(-8, 1));
    store<usize>(cBuf + 8, Q_NEG_ONE);
    store<usize>(cBuf + 12, ratFromI64(9, 1));
    const r0 = simplexAddRow(vBuf, cBuf, 4);

    // Row 1: (1/2)x0 - 12x1 - (1/2)x2 + 3x3 <= 0
    store<usize>(cBuf, ratFromI64(1, 2));
    store<usize>(cBuf + 4, ratFromI64(-12, 1));
    store<usize>(cBuf + 8, ratFromI64(-1, 2));
    store<usize>(cBuf + 12, ratFromI64(3, 1));
    const r1 = simplexAddRow(vBuf, cBuf, 4);

    // Row 2: x2 <= 1, and objective row (3/4)x0 - 20x1 + (1/2)x2 - 6x3 >= 1
    store<usize>(cBuf, ratFromI64(3, 4));
    store<usize>(cBuf + 4, ratFromI64(-20, 1));
    store<usize>(cBuf + 8, ratFromI64(1, 2));
    store<usize>(cBuf + 12, ratFromI64(-6, 1));
    const rObj = simplexAddRow(vBuf, cBuf, 4);

    for (let i = 0; i < 4; i++) {
      if (!simplexAssertLower(i, Q_ZERO, false, i)) unreachable();
    }
    if (!simplexAssertUpper(2, Q_ONE, false, 10)) unreachable();
    if (!simplexAssertUpper(r0, Q_ZERO, false, 11)) unreachable();
    if (!simplexAssertUpper(r1, Q_ZERO, false, 12)) unreachable();

    // Optimal value of Beale's LP is 5/4 (at x0=1, x1=0, x2=1, x3=0 -> (3/4)*1 + (1/2)*1 = 5/4)!
    simplexPush();
    if (!simplexAssertLower(rObj, ratFromI64(5, 4), false, 13)) unreachable();
    if (!simplexCheck()) unreachable();
    acc = hashCurrentModel(acc);
    simplexPop();

    // Strict > 5/4 MUST be UNSAT!
    simplexPush();
    const ok = simplexAssertLower(rObj, ratFromI64(5, 4), true, 14);
    if (ok && simplexCheck()) unreachable();
    simplexVerifyUnsatCertificate();
    acc = mix64(acc, 0xBEAE_0005);
    simplexPop();

    arenaRewind(mark);
  }

  return acc;
}

const EDGES_U = memory.data<i32>([0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 1, 2]);
const EDGES_V = memory.data<i32>([1, 2, 2, 3, 3, 4, 4, 5, 5, 3, 4, 5]);
const EDGE_CAPS = memory.data<i64>([7, 6, 3, 5, 4, 4, 3, 6, 7, 2, 3, 5]);

// ---- Suite 4: Incremental Push/Pop Query Sequence (Network Flow / Resource Balancing) ----
export function runSuite4IncrementalPushPop(acc: u64): u64 {
  const mark = arenaMark();
  // 12 directed edge flow variables on a 6-node network with exact flow conservation equalities
  const nEdges = 12;
  const nNodes = 6;
  const eu = EDGES_U;
  const ev = EDGES_V;

  simplexCreate(nEdges, nNodes + 4);
  const vBuf = arenaAllocI32(nEdges);
  const cBuf = arenaAllocPtrs(nEdges);

  // Flow conservation at intermediate nodes 1..4: sum(in) - sum(out) == 0
  for (let node = 1; node <= 4; node++) {
    let len = 0;
    for (let e = 0; e < nEdges; e++) {
      if (load<i32>(ev + ((<usize>e) << 2)) == node) {
        store<i32>(vBuf + ((<usize>len) << 2), e);
        store<usize>(cBuf + ((<usize>len) << 2), Q_ONE);
        len++;
      } else if (load<i32>(eu + ((<usize>e) << 2)) == node) {
        store<i32>(vBuf + ((<usize>len) << 2), e);
        store<usize>(cBuf + ((<usize>len) << 2), Q_NEG_ONE);
        len++;
      }
    }
    const sBal = simplexAddRow(vBuf, cBuf, len);
    if (!simplexAssertEq(sBal, Q_ZERO, node)) unreachable();
  }

  // Total flow leaving source 0: f_0 + f_1
  store<i32>(vBuf, 0); store<i32>(vBuf + 4, 1);
  store<usize>(cBuf, Q_ONE); store<usize>(cBuf + 4, Q_ONE);
  const sFlow = simplexAddRow(vBuf, cBuf, 2);

  // Edge capacities: 0 <= f_e <= cap_e
  for (let e = 0; e < nEdges; e++) {
    if (!simplexAssertLower(e, Q_ZERO, false, 20 + e)) unreachable();
    if (!simplexAssertUpper(e, ratFromI64(load<i64>(EDGE_CAPS + ((<usize>e) << 3)), 1), false, 40 + e)) unreachable();
  }

  // Incremental binary search over exact max-flow using push/pop!
  // Max flow out of node 0 is capped by 7 + 6 = 13 (actually min-cut = 13!).
  let lo: i64 = 0;
  let hi: i64 = 16;
  while (lo < hi) {
    const mid = (lo + hi + 1) >> 1;
    simplexPush();
    const ok = simplexAssertLower(sFlow, ratFromI64(mid, 1), false, 100);
    if (ok && simplexCheck()) {
      acc = hashCurrentModel(acc);
      lo = mid;
    } else {
      simplexVerifyUnsatCertificate();
      hi = mid - 1;
    }
    simplexPop();
  }
  // Exact max flow MUST be 13 (e0=7 -> e3=5,e10=2 -> e7=5,e8=2; e1=6 -> e5=1,e11=5 -> e8+=1)!
  if (lo != 13) unreachable();
  acc = mix64(acc, <u64>lo);

  // Nested push/pop: tighten edge 0 capacity to 9/2 and re-verify max flow drops to 21/2!
  simplexPush();
  if (!simplexAssertUpper(0, ratFromI64(9, 2), false, 200)) unreachable();
  simplexPush();
  if (!simplexAssertLower(sFlow, ratFromI64(21, 2), false, 201)) unreachable();
  if (!simplexCheck()) unreachable();
  acc = hashCurrentModel(acc);
  simplexPop();
  simplexPush();
  const okOver = simplexAssertLower(sFlow, ratFromI64(21, 2), true, 202);
  if (okOver && simplexCheck()) unreachable();
  simplexVerifyUnsatCertificate();
  simplexPop();
  simplexPop();

  arenaRewind(mark);
  return acc;
}

// ---- Suite 5: DPLL(T) Disjunctive LRA Job-Shop Scheduling with Theory Propagation ----
// Schedules jobs on shared machines: pairwise non-overlap disjunctions
// (t_i + d_i <= t_j) OR (t_j + d_j <= t_i), plus precedence & strict makespan deadlines!
export function runSuite5DpllTScheduling(acc: u64): u64 {
  for (let scenario = 0; scenario < 6; scenario++) {
    const mark = arenaMark();
    const nJobs = 7 + (scenario % 3); // 7..9 jobs
    // Pairwise difference slacks for machine conflicts
    const maxPairs = (nJobs * (nJobs - 1)) >> 1;
    simplexCreate(nJobs, maxPairs + nJobs + 4);
    dpllInit(maxPairs * 2 + 16, maxPairs + 16, maxPairs * 3 + 32);

    const dur = arenaAllocPtrs(nJobs);
    const machine = arenaAllocI32(nJobs);
    for (let i = 0; i < nJobs; i++) {
      const dNum: i64 = <i64>(2 + ((i * 5 + scenario * 3) % 7));
      const dDen: i64 = <i64>(1 + ((i + scenario) % 3)); // fractional durations!
      store<usize>(dur + ((<usize>i) << 2), ratFromI64(dNum, dDen));
      store<i32>(machine + ((<usize>i) << 2), i % 2); // 2 shared machines
      // Release time t_i >= 0
      if (!simplexAssertLower(i, Q_ZERO, false, 500 + i)) unreachable();
    }

    // Precedence chain between jobs on different machines: t_{i} + d_i / 2 < t_{i+1}
    const vBuf = arenaAllocI32(2);
    const cBuf = arenaAllocPtrs(2);
    for (let i = 0; i + 2 < nJobs; i += 2) {
      store<i32>(vBuf, i);
      store<i32>(vBuf + 4, i + 1);
      store<usize>(cBuf, Q_ONE);
      store<usize>(cBuf + 4, Q_NEG_ONE);
      const sPrec = simplexAddRow(vBuf, cBuf, 2); // t_i - t_{i+1}
      const halfD = ratMul(load<usize>(dur + ((<usize>i) << 2)), ratFromI64(1, 2));
      if (!simplexAssertUpper(sPrec, ratMul(Q_NEG_ONE, halfD), true, 600 + i)) unreachable();
    }

    // Compute tight feasible makespan deadline H (or slightly infeasible on scenario 5!)
    let sumM0 = Q_ZERO;
    let sumM1 = Q_ZERO;
    for (let i = 0; i < nJobs; i++) {
      const di = load<usize>(dur + ((<usize>i) << 2));
      if (load<i32>(machine + ((<usize>i) << 2)) == 0) sumM0 = ratAdd(sumM0, di);
      else sumM1 = ratAdd(sumM1, di);
    }
    const maxLoad = ratCmp(sumM0, sumM1) >= 0 ? sumM0 : sumM1;
    const makeUnsat = scenario == 5;
    const horizon = makeUnsat
      ? ratAdd(maxLoad, ratFromI64(-1, 3)) // strictly less than sum of durations on bottleneck machine -> UNSAT!
      : ratAdd(maxLoad, ratFromI64(4, 1));

    // Deadline constraints: t_i + d_i <= horizon  <=>  t_i <= horizon - d_i
    for (let i = 0; i < nJobs; i++) {
      const di = load<usize>(dur + ((<usize>i) << 2));
      const latest = ratAdd(horizon, ratMul(Q_NEG_ONE, di));
      if (!simplexAssertUpper(i, latest, false, 700 + i)) unreachable();
    }

    // Disjunctive non-overlap clauses for every pair (i, j) on the same machine:
    // (t_i - t_j <= -d_i) OR (t_i - t_j >= d_j)  [recorded as (s_ij <= -d_i) OR (s_ji <= -d_j)]
    const pairI = arenaAllocI32(maxPairs);
    const pairJ = arenaAllocI32(maxPairs);
    let numPairs = 0;
    for (let i = 0; i < nJobs; i++) {
      for (let j = i + 1; j < nJobs; j++) {
        if (load<i32>(machine + ((<usize>i) << 2)) != load<i32>(machine + ((<usize>j) << 2))) continue;
        store<i32>(vBuf, i);
        store<i32>(vBuf + 4, j);
        store<usize>(cBuf, Q_ONE);
        store<usize>(cBuf + 4, Q_NEG_ONE);
        const sDiff = simplexAddRow(vBuf, cBuf, 2); // t_i - t_j

        const di = load<usize>(dur + ((<usize>i) << 2));
        const dj = load<usize>(dur + ((<usize>j) << 2));
        // Atom A: t_i - t_j <= -d_i  (job i before job j)
        const aBefore = dpllAddAtom(sDiff, ATOM_LE, ratMul(Q_NEG_ONE, di));
        // Atom B: t_i - t_j >= d_j   (job j before job i)  <=>  !(t_i - t_j < d_j)
        const aNotAfter = dpllAddAtom(sDiff, ATOM_LT, dj);
        // Clause: aBefore OR !aNotAfter
        dpllAddClause2(aBefore << 1, (aNotAfter << 1) | 1);

        store<i32>(pairI + ((<usize>numPairs) << 2), i);
        store<i32>(pairJ + ((<usize>numPairs) << 2), j);
        numPairs++;
      }
    }

    const sat = dpllSolveDisjunctive();
    if (makeUnsat) {
      if (sat) unreachable();
      acc = mix64(acc, 0xD911_0000 + <u64>scenario);
    } else {
      if (!sat) unreachable();
      acc = hashCurrentModel(acc);

      // Independently verify concrete Q-schedule satisfies EVERY non-overlap disjunction & deadline!
      for (let i = 0; i < nJobs; i++) {
        const ti = simplexModelVar(i);
        const di = load<usize>(dur + ((<usize>i) << 2));
        if (ratCmp(ti, Q_ZERO) < 0) unreachable();
        if (ratCmp(ratAdd(ti, di), horizon) > 0) unreachable();
      }
      for (let p = 0; p < numPairs; p++) {
        const i = load<i32>(pairI + ((<usize>p) << 2));
        const j = load<i32>(pairJ + ((<usize>p) << 2));
        const ti = simplexModelVar(i);
        const tj = simplexModelVar(j);
        const di = load<usize>(dur + ((<usize>i) << 2));
        const dj = load<usize>(dur + ((<usize>j) << 2));
        const iBeforeJ = ratCmp(ratAdd(ti, di), tj) <= 0;
        const jBeforeI = ratCmp(ratAdd(tj, dj), ti) <= 0;
        if (!iBeforeJ && !jBeforeI) unreachable();
      }
    }

    arenaRewind(mark);
  }
  return acc;
}
