// Theory Propagation & DPLL(T) Disjunctive LRA Solver built atop Incremental Dual Simplex.
// Performs tableau-row bound propagation over registered LRA atoms and solves
// Boolean CNF combinations of linear inequalities using incremental push/pop.

import { arenaAllocI32, arenaAllocPtrs, zeroI32 } from "./arena";
import {
  D_ZERO,
  deltaAddMul,
  deltaCmp,
  deltaLowerBound,
  deltaUpperBound
} from "./delta";
import { ratSign } from "./rational";
import {
  getBasicVar,
  getHasLower,
  getHasUpper,
  getLowerVal,
  getUpperVal,
  numRows,
  simplexAssertLower,
  simplexAssertUpper,
  simplexCheck,
  simplexPop,
  simplexPush,
  tabGet,
  totalVars
} from "./simplex";

// Atom kind:
//   0: var <= bound
//   1: var <  bound
//   2: var >= bound
//   3: var >  bound
export const ATOM_LE: i32 = 0;
export const ATOM_LT: i32 = 1;
export const ATOM_GE: i32 = 2;
export const ATOM_GT: i32 = 3;

export let statTheoryProps: u64 = 0;
export let statDpllNodes: u64 = 0;

export function propResetStats(): void {
  statTheoryProps = 0;
  statDpllNodes = 0;
}

// Registered LRA atoms for theory propagation & DPLL(T)
let maxAtoms: i32 = 0;
export let numAtoms: i32 = 0;
let atomVar: usize = 0;
let atomKind: usize = 0;
let atomBound: usize = 0; // Rational ptr

// Clauses over atoms: each literal is (atomId << 1) | negBit (negBit=1 means negated atom)
let numClauses: i32 = 0;
let clauseOff: usize = 0;
let clauseLen: usize = 0;
let clauseLits: usize = 0;
let clauseLitsUsed: i32 = 0;

// Atom truth assignment: 0=undef, 1=true, -1=false
let atomVal: usize = 0;

export function dpllInit(atomCap: i32, clauseCap: i32, litCap: i32): void {
  maxAtoms = atomCap;
  numAtoms = 0;
  atomVar = arenaAllocI32(atomCap);
  atomKind = arenaAllocI32(atomCap);
  atomBound = arenaAllocPtrs(atomCap);
  atomVal = arenaAllocI32(atomCap);
  zeroI32(atomVal, atomCap);

  numClauses = 0;
  clauseOff = arenaAllocI32(clauseCap);
  clauseLen = arenaAllocI32(clauseCap);
  clauseLits = arenaAllocI32(litCap);
  clauseLitsUsed = 0;
}

export function dpllAddAtom(v: i32, kind: i32, boundQ: usize): i32 {
  const id = numAtoms;
  if (id >= maxAtoms) unreachable();
  numAtoms = id + 1;
  const off = (<usize>id) << 2;
  store<i32>(atomVar + off, v);
  store<i32>(atomKind + off, kind);
  store<usize>(atomBound + off, boundQ);
  return id;
}

export function dpllAddClause2(lit0: i32, lit1: i32): void {
  const c = numClauses;
  numClauses = c + 1;
  store<i32>(clauseOff + ((<usize>c) << 2), clauseLitsUsed);
  store<i32>(clauseLen + ((<usize>c) << 2), 2);
  store<i32>(clauseLits + ((<usize>clauseLitsUsed) << 2), lit0);
  store<i32>(clauseLits + ((<usize>(clauseLitsUsed + 1)) << 2), lit1);
  clauseLitsUsed += 2;
}

export function dpllAddClause3(lit0: i32, lit1: i32, lit2: i32): void {
  const c = numClauses;
  numClauses = c + 1;
  store<i32>(clauseOff + ((<usize>c) << 2), clauseLitsUsed);
  store<i32>(clauseLen + ((<usize>c) << 2), 3);
  store<i32>(clauseLits + ((<usize>clauseLitsUsed) << 2), lit0);
  store<i32>(clauseLits + ((<usize>(clauseLitsUsed + 1)) << 2), lit1);
  store<i32>(clauseLits + ((<usize>(clauseLitsUsed + 2)) << 2), lit2);
  clauseLitsUsed += 3;
}

// Assert an LRA atom (with polarity `truth = true` or `false`) into Dual Simplex.
// Negations:
//   !(v <= b)  <=>  v > b
//   !(v <  b)  <=>  v >= b
//   !(v >= b)  <=>  v < b
//   !(v >  b)  <=>  v <= b
function assertAtomToSimplex(atomId: i32, truth: bool): bool {
  const off = (<usize>atomId) << 2;
  const v = load<i32>(atomVar + off);
  const k = load<i32>(atomKind + off);
  const b = load<usize>(atomBound + off);

  if (truth) {
    if (k == ATOM_LE) return simplexAssertUpper(v, b, false, atomId);
    if (k == ATOM_LT) return simplexAssertUpper(v, b, true, atomId);
    if (k == ATOM_GE) return simplexAssertLower(v, b, false, atomId);
    return simplexAssertLower(v, b, true, atomId);
  } else {
    if (k == ATOM_LE) return simplexAssertLower(v, b, true, atomId);
    if (k == ATOM_LT) return simplexAssertLower(v, b, false, atomId);
    if (k == ATOM_GE) return simplexAssertUpper(v, b, true, atomId);
    return simplexAssertUpper(v, b, false, atomId);
  }
}

// Compute implied lower/upper bounds for basic row `r` from non-basic bounds,
// and check if any unassigned atom on `bv` is now theory-entailed or theory-falsified!
// Returns: 0 = ok, -1 = conflict
function theoryPropagateRows(assignStack: usize, assignTopPtr: usize): i32 {
  for (let r = 0; r < numRows; r++) {
    const bv = getBasicVar(r);

    let canLower = true;
    let canUpper = true;
    let impLower = D_ZERO;
    let impUpper = D_ZERO;

    for (let j = 0; j < totalVars; j++) {
      const a = tabGet(r, j);
      const s = ratSign(a);
      if (s == 0) continue;
      if (s > 0) {
        if (canLower) {
          if (getHasLower(j)) impLower = deltaAddMul(impLower, a, getLowerVal(j));
          else canLower = false;
        }
        if (canUpper) {
          if (getHasUpper(j)) impUpper = deltaAddMul(impUpper, a, getUpperVal(j));
          else canUpper = false;
        }
      } else {
        if (canLower) {
          if (getHasUpper(j)) impLower = deltaAddMul(impLower, a, getUpperVal(j));
          else canLower = false;
        }
        if (canUpper) {
          if (getHasLower(j)) impUpper = deltaAddMul(impUpper, a, getLowerVal(j));
          else canUpper = false;
        }
      }
      if (!canLower && !canUpper) break;
    }

    if (!canLower && !canUpper) continue;

    // Check unassigned atoms mentioning `bv`
    for (let id = 0; id < numAtoms; id++) {
      const aOff = (<usize>id) << 2;
      if (load<i32>(atomVal + aOff) != 0) continue;
      if (load<i32>(atomVar + aOff) != bv) continue;

      const k = load<i32>(atomKind + aOff);
      const b = load<usize>(atomBound + aOff);
      let implied: i32 = 0; // +1 = true, -1 = false

      if (k == ATOM_LE || k == ATOM_LT) {
        const upB = deltaUpperBound(b, k == ATOM_LT);
        // If impUpper <= upB => atom is GUARANTEED TRUE
        if (canUpper && deltaCmp(impUpper, upB) <= 0) implied = 1;
        // If impLower > upB => atom is GUARANTEED FALSE
        else if (canLower && deltaCmp(impLower, upB) > 0) implied = -1;
      } else {
        const loB = deltaLowerBound(b, k == ATOM_GT);
        // If impLower >= loB => atom is GUARANTEED TRUE
        if (canLower && deltaCmp(impLower, loB) >= 0) implied = 1;
        // If impUpper < loB => atom is GUARANTEED FALSE
        else if (canUpper && deltaCmp(impUpper, loB) < 0) implied = -1;
      }

      if (implied != 0) {
        statTheoryProps++;
        store<i32>(atomVal + aOff, implied);
        const top = load<i32>(assignTopPtr);
        store<i32>(assignStack + ((<usize>top) << 2), id);
        store<i32>(assignTopPtr, top + 1);
        if (!assertAtomToSimplex(id, implied > 0)) return -1;
      }
    }
  }
  return 0;
}

// Evaluate CNF literal (atomId << 1) | negBit: 1=true, -1=false, 0=undef
@inline
function evalCnfLit(lit: i32): i32 {
  const v = load<i32>(atomVal + ((<usize>(lit >> 1)) << 2));
  return (lit & 1) != 0 ? -v : v;
}

// Boolean unit propagation + LRA theory propagation + Dual Simplex consistency check.
function propagateAll(assignStack: usize, assignTopPtr: usize): bool {
  let changed = true;
  while (changed) {
    changed = false;
    // 1. Boolean unit propagation across CNF clauses
    for (let c = 0; c < numClauses; c++) {
      const off = load<i32>(clauseOff + ((<usize>c) << 2));
      const len = load<i32>(clauseLen + ((<usize>c) << 2));
      let sat = false;
      let undefCnt: i32 = 0;
      let unitLit: i32 = 0;
      for (let i = 0; i < len; i++) {
        const lit = load<i32>(clauseLits + ((<usize>(off + i)) << 2));
        const ev = evalCnfLit(lit);
        if (ev == 1) {
          sat = true;
          break;
        } else if (ev == 0) {
          undefCnt++;
          unitLit = lit;
        }
      }
      if (sat) continue;
      if (undefCnt == 0) return false; // Boolean conflict
      if (undefCnt == 1) {
        const id = unitLit >> 1;
        const truth = (unitLit & 1) == 0;
        store<i32>(atomVal + ((<usize>id) << 2), truth ? 1 : -1);
        const top = load<i32>(assignTopPtr);
        store<i32>(assignStack + ((<usize>top) << 2), id);
        store<i32>(assignTopPtr, top + 1);
        if (!assertAtomToSimplex(id, truth)) return false;
        changed = true;
      }
    }
    // 2. Theory propagation over tableau rows
    const beforeTop = load<i32>(assignTopPtr);
    if (theoryPropagateRows(assignStack, assignTopPtr) < 0) return false;
    if (load<i32>(assignTopPtr) > beforeTop) changed = true;
  }

  // 3. Full incremental Dual Simplex consistency check
  return simplexCheck();
}

function unwindAtoms(assignStack: usize, assignTopPtr: usize, mark: i32): void {
  let top = load<i32>(assignTopPtr);
  while (top > mark) {
    top--;
    const id = load<i32>(assignStack + ((<usize>top) << 2));
    store<i32>(atomVal + ((<usize>id) << 2), 0);
  }
  store<i32>(assignTopPtr, mark);
}

// Recursive DPLL(T) search with incremental Dual Simplex push/pop and theory propagation.
function dpllSearch(assignStack: usize, assignTopPtr: usize): bool {
  statDpllNodes++;
  if (!propagateAll(assignStack, assignTopPtr)) return false;

  // Pick first unassigned atom in an unsatisfied clause
  let branchLit: i32 = -1;
  for (let c = 0; c < numClauses; c++) {
    const off = load<i32>(clauseOff + ((<usize>c) << 2));
    const len = load<i32>(clauseLen + ((<usize>c) << 2));
    let sat = false;
    let firstUndef: i32 = -1;
    for (let i = 0; i < len; i++) {
      const lit = load<i32>(clauseLits + ((<usize>(off + i)) << 2));
      const ev = evalCnfLit(lit);
      if (ev == 1) {
        sat = true;
        break;
      } else if (ev == 0 && firstUndef < 0) {
        firstUndef = lit;
      }
    }
    if (!sat) {
      branchLit = firstUndef;
      break;
    }
  }

  if (branchLit < 0) {
    // All disjunctive clauses satisfied AND Dual Simplex is consistent -> SAT!
    return true;
  }

  const id = branchLit >> 1;
  const firstTruth = (branchLit & 1) == 0;
  const mark = load<i32>(assignTopPtr);

  // Branch 1: try `branchLit` = true
  simplexPush();
  store<i32>(atomVal + ((<usize>id) << 2), firstTruth ? 1 : -1);
  store<i32>(assignStack + ((<usize>mark) << 2), id);
  store<i32>(assignTopPtr, mark + 1);
  if (assertAtomToSimplex(id, firstTruth)) {
    if (dpllSearch(assignStack, assignTopPtr)) return true;
  }
  simplexPop();
  unwindAtoms(assignStack, assignTopPtr, mark);

  // Branch 2: try `~branchLit` = true
  simplexPush();
  store<i32>(atomVal + ((<usize>id) << 2), firstTruth ? -1 : 1);
  store<i32>(assignStack + ((<usize>mark) << 2), id);
  store<i32>(assignTopPtr, mark + 1);
  if (assertAtomToSimplex(id, !firstTruth)) {
    if (dpllSearch(assignStack, assignTopPtr)) return true;
  }
  simplexPop();
  unwindAtoms(assignStack, assignTopPtr, mark);

  return false;
}

export function dpllSolveDisjunctive(): bool {
  const assignStack = arenaAllocI32(numAtoms + 8);
  const assignTopPtr = arenaAllocI32(1);
  store<i32>(assignTopPtr, 0);
  return dpllSearch(assignStack, assignTopPtr);
}
