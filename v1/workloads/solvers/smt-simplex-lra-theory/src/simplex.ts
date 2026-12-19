// Dutertre-de Moura Incremental Exact Rational Dual Simplex Solver
// Features:
// - Exact rational tableau over Q (basic rows x_i = sum_j a_{ij} x_j)
// - Non-basic & basic delta-rational bound vectors (strict & non-strict inequalities)
// - Incremental push/pop bound undo trail (preserves pivoted tableau across backtracking!)
// - Bland's rule anti-cycling pivoting
// - Exact Farkas infeasibility conflict extraction & independent certificate verification
// - Exact concrete Q-model extraction via infinitesimal delta0 projection

import {
  arenaAllocI32,
  arenaAllocPtrs,
  fillI32,
  zeroI32
} from "./arena";
import {
  D_ZERO,
  deltaAddMul,
  deltaCmp,
  deltaDivRat,
  deltaEval,
  deltaLowerBound,
  deltaScaleHalf,
  deltaSub,
  deltaTightenConcrete,
  deltaUpperBound
} from "./delta";
import {
  Q_NEG_ONE,
  Q_ONE,
  Q_ZERO,
  ratAdd,
  ratCmp,
  ratDiv,
  ratInv,
  ratIsZero,
  ratMul,
  ratNeg,
  ratSign
} from "./rational";

// Global solver state (initialized per problem via simplexCreate, zero GC)
export let numOrigVars: i32 = 0;
export let numRows: i32 = 0;
export let totalVars: i32 = 0;

// Tableau storage: dense row-major matrix of Rational pointers [numRows x totalVars]
// Row r represents: basicVar[r] = sum_{j != basicVar[r]} tab[r * totalVars + j] * x_j
export let tabMat: usize = 0;
export let basicVar: usize = 0; // i32[numRows]: variable id basic in row r
export let varRow: usize = 0;   // i32[totalVars]: row index if basic, -1 if non-basic

// Current delta-rational valuation beta[v] for all variables
export let betaVec: usize = 0;

// Bound vectors (delta-rational pointers + presence flags + reason atom IDs)
export let hasLower: usize = 0;
export let hasUpper: usize = 0;
export let lowerVal: usize = 0;
export let upperVal: usize = 0;
export let lowerReason: usize = 0;
export let upperReason: usize = 0;

// Incremental push/pop bound undo trail
const MAX_TRAIL: i32 = 4096;
const MAX_SCOPES: i32 = 256;
let trailVar: usize = 0;
let trailIsUpper: usize = 0;
let trailOldHas: usize = 0;
let trailOldVal: usize = 0;
let trailOldReason: usize = 0;
let trailTop: i32 = 0;

let scopeMarks: usize = 0;
let scopeTop: i32 = 0;

// Conflict state (populated when check() or assert returns UNSAT)
export let conflictDirectVar: i32 = -1;
export let conflictRow: i32 = -1;
export let conflictNeedLower: bool = false; // true if basicVar[conflictRow] < lower
export let conflictLen: i32 = 0;
export let conflictReasons: usize = 0; // i32[totalVars + 2]

// Concrete Q-model vector for original variables
export let modelQ: usize = 0; // usize[numOrigVars] of Rational ptrs

// Solver telemetry counters (accumulated across benchmark)
export let statPivots: u64 = 0;
export let statChecks: u64 = 0;
export let statPushes: u64 = 0;
export let statPops: u64 = 0;
export let statConflicts: u64 = 0;
export let statAssertions: u64 = 0;

export function simplexResetStats(): void {
  statPivots = 0;
  statChecks = 0;
  statPushes = 0;
  statPops = 0;
  statConflicts = 0;
  statAssertions = 0;
}

@inline
export function tabGet(r: i32, c: i32): usize {
  return load<usize>(tabMat + ((<usize>(r * totalVars + c)) << 2));
}

@inline
function tabSet(r: i32, c: i32, val: usize): void {
  store<usize>(tabMat + ((<usize>(r * totalVars + c)) << 2), val);
}

@inline
export function getBasicVar(r: i32): i32 {
  return load<i32>(basicVar + ((<usize>r) << 2));
}

@inline
export function getVarRow(v: i32): i32 {
  return load<i32>(varRow + ((<usize>v) << 2));
}

@inline
export function getBeta(v: i32): usize {
  return load<usize>(betaVec + ((<usize>v) << 2));
}

@inline
function setBeta(v: i32, d: usize): void {
  store<usize>(betaVec + ((<usize>v) << 2), d);
}

@inline
export function getHasLower(v: i32): bool {
  return load<i32>(hasLower + ((<usize>v) << 2)) != 0;
}

@inline
export function getHasUpper(v: i32): bool {
  return load<i32>(hasUpper + ((<usize>v) << 2)) != 0;
}

@inline
export function getLowerVal(v: i32): usize {
  return load<usize>(lowerVal + ((<usize>v) << 2));
}

@inline
export function getUpperVal(v: i32): usize {
  return load<usize>(upperVal + ((<usize>v) << 2));
}

@inline
export function getLowerReason(v: i32): i32 {
  return load<i32>(lowerReason + ((<usize>v) << 2));
}

@inline
export function getUpperReason(v: i32): i32 {
  return load<i32>(upperReason + ((<usize>v) << 2));
}

// Create a fresh Dual Simplex tableau with `nOrig` structural variables and capacity for `maxRows` slack rows.
export function simplexCreate(nOrig: i32, maxRows: i32): void {
  numOrigVars = nOrig;
  numRows = 0;
  totalVars = nOrig + maxRows;

  tabMat = arenaAllocPtrs(maxRows * totalVars);
  for (let i = 0; i < maxRows * totalVars; i++) {
    store<usize>(tabMat + ((<usize>i) << 2), Q_ZERO);
  }

  basicVar = arenaAllocI32(maxRows);
  fillI32(basicVar, maxRows, -1);

  varRow = arenaAllocI32(totalVars);
  fillI32(varRow, totalVars, -1);

  betaVec = arenaAllocPtrs(totalVars);
  for (let i = 0; i < totalVars; i++) {
    store<usize>(betaVec + ((<usize>i) << 2), D_ZERO);
  }

  hasLower = arenaAllocI32(totalVars);
  hasUpper = arenaAllocI32(totalVars);
  zeroI32(hasLower, totalVars);
  zeroI32(hasUpper, totalVars);

  lowerVal = arenaAllocPtrs(totalVars);
  upperVal = arenaAllocPtrs(totalVars);
  lowerReason = arenaAllocI32(totalVars);
  upperReason = arenaAllocI32(totalVars);
  fillI32(lowerReason, totalVars, -1);
  fillI32(upperReason, totalVars, -1);

  trailVar = arenaAllocI32(MAX_TRAIL);
  trailIsUpper = arenaAllocI32(MAX_TRAIL);
  trailOldHas = arenaAllocI32(MAX_TRAIL);
  trailOldVal = arenaAllocPtrs(MAX_TRAIL);
  trailOldReason = arenaAllocI32(MAX_TRAIL);
  trailTop = 0;

  scopeMarks = arenaAllocI32(MAX_SCOPES);
  scopeTop = 0;

  conflictDirectVar = -1;
  conflictRow = -1;
  conflictLen = 0;
  conflictReasons = arenaAllocI32(totalVars + 4);

  modelQ = arenaAllocPtrs(nOrig);
}

// Define a new slack variable s = sum_{k} coeffs[k] * x_{vars[k]} and add its basic row to the tableau.
// Must be called during setup (before pivots, when all original vars are non-basic).
// Returns the slack variable ID (in [numOrigVars .. totalVars)).
export function simplexAddRow(varsPtr: usize, coeffsPtr: usize, len: i32): i32 {
  const r = numRows;
  const sVar = numOrigVars + r;
  numRows = r + 1;

  store<i32>(basicVar + ((<usize>r) << 2), sVar);
  store<i32>(varRow + ((<usize>sVar) << 2), r);

  let initVal = D_ZERO;
  for (let k = 0; k < len; k++) {
    const v = load<i32>(varsPtr + ((<usize>k) << 2));
    const c = load<usize>(coeffsPtr + ((<usize>k) << 2));
    if (ratIsZero(c)) continue;
    const prev = tabGet(r, v);
    tabSet(r, v, ratAdd(prev, c));
    initVal = deltaAddMul(initVal, c, getBeta(v));
  }
  setBeta(sVar, initVal);
  return sVar;
}

export function simplexPush(): void {
  if (scopeTop >= MAX_SCOPES) unreachable();
  store<i32>(scopeMarks + ((<usize>scopeTop) << 2), trailTop);
  scopeTop++;
  statPushes++;
}

export function simplexPop(): void {
  if (scopeTop <= 0) unreachable();
  scopeTop--;
  const mark = load<i32>(scopeMarks + ((<usize>scopeTop) << 2));
  while (trailTop > mark) {
    trailTop--;
    const idx = (<usize>trailTop) << 2;
    const v = load<i32>(trailVar + idx);
    const isUp = load<i32>(trailIsUpper + idx) != 0;
    const oldHas = load<i32>(trailOldHas + idx);
    const oldVal = load<usize>(trailOldVal + idx);
    const oldReason = load<i32>(trailOldReason + idx);
    const vOff = (<usize>v) << 2;
    if (isUp) {
      store<i32>(hasUpper + vOff, oldHas);
      store<usize>(upperVal + vOff, oldVal);
      store<i32>(upperReason + vOff, oldReason);
    } else {
      store<i32>(hasLower + vOff, oldHas);
      store<usize>(lowerVal + vOff, oldVal);
      store<i32>(lowerReason + vOff, oldReason);
    }
  }
  conflictDirectVar = -1;
  conflictRow = -1;
  conflictLen = 0;
  statPops++;
}

function recordTrail(v: i32, isUpper: bool): void {
  if (trailTop >= MAX_TRAIL) unreachable();
  const idx = (<usize>trailTop) << 2;
  const vOff = (<usize>v) << 2;
  store<i32>(trailVar + idx, v);
  store<i32>(trailIsUpper + idx, isUpper ? 1 : 0);
  if (isUpper) {
    store<i32>(trailOldHas + idx, load<i32>(hasUpper + vOff));
    store<usize>(trailOldVal + idx, load<usize>(upperVal + vOff));
    store<i32>(trailOldReason + idx, load<i32>(upperReason + vOff));
  } else {
    store<i32>(trailOldHas + idx, load<i32>(hasLower + vOff));
    store<usize>(trailOldVal + idx, load<usize>(lowerVal + vOff));
    store<i32>(trailOldReason + idx, load<i32>(lowerReason + vOff));
  }
  trailTop++;
}

// Update a non-basic variable `nbVar` to new delta-value `newVal`, maintaining all basic row invariants!
function updateNonBasic(nbVar: i32, newVal: usize): void {
  const diff = deltaSub(newVal, getBeta(nbVar));
  setBeta(nbVar, newVal);
  for (let r = 0; r < numRows; r++) {
    const a = tabGet(r, nbVar);
    if (!ratIsZero(a)) {
      const bv = getBasicVar(r);
      setBeta(bv, deltaAddMul(getBeta(bv), a, diff));
    }
  }
}

function recordDirectConflict(v: i32): void {
  conflictDirectVar = v;
  conflictRow = -1;
  conflictLen = 0;
  const lr = getLowerReason(v);
  const ur = getUpperReason(v);
  if (lr >= 0) {
    store<i32>(conflictReasons + ((<usize>conflictLen) << 2), lr);
    conflictLen++;
  }
  if (ur >= 0 && ur != lr) {
    store<i32>(conflictReasons + ((<usize>conflictLen) << 2), ur);
    conflictLen++;
  }
  statConflicts++;
}

// Assert lower bound: v >= val (or v > val if strict), tagged with `reason`.
// Returns false immediately if direct bound contradiction (lower > upper) occurs.
export function simplexAssertLower(v: i32, boundQ: usize, strict: bool, reason: i32): bool {
  statAssertions++;
  const b = deltaLowerBound(boundQ, strict);
  if (getHasLower(v) && deltaCmp(b, getLowerVal(v)) <= 0) {
    return true; // Redundant (weaker or equal to existing lower bound)
  }
  recordTrail(v, false);
  const vOff = (<usize>v) << 2;
  store<i32>(hasLower + vOff, 1);
  store<usize>(lowerVal + vOff, b);
  store<i32>(lowerReason + vOff, reason);

  if (getHasUpper(v) && deltaCmp(b, getUpperVal(v)) > 0) {
    recordDirectConflict(v);
    return false;
  }

  // If v is non-basic and beta[v] < b, immediately update beta[v] = b
  if (getVarRow(v) < 0 && deltaCmp(getBeta(v), b) < 0) {
    updateNonBasic(v, b);
  }
  return true;
}

// Assert upper bound: v <= val (or v < val if strict), tagged with `reason`.
// Returns false immediately if direct bound contradiction (lower > upper) occurs.
export function simplexAssertUpper(v: i32, boundQ: usize, strict: bool, reason: i32): bool {
  statAssertions++;
  const b = deltaUpperBound(boundQ, strict);
  if (getHasUpper(v) && deltaCmp(b, getUpperVal(v)) >= 0) {
    return true; // Redundant
  }
  recordTrail(v, true);
  const vOff = (<usize>v) << 2;
  store<i32>(hasUpper + vOff, 1);
  store<usize>(upperVal + vOff, b);
  store<i32>(upperReason + vOff, reason);

  if (getHasLower(v) && deltaCmp(getLowerVal(v), b) > 0) {
    recordDirectConflict(v);
    return false;
  }

  // If v is non-basic and beta[v] > b, immediately update beta[v] = b
  if (getVarRow(v) < 0 && deltaCmp(getBeta(v), b) > 0) {
    updateNonBasic(v, b);
  }
  return true;
}

// Assert exact equality v == val (both lower and upper non-strict bounds).
export function simplexAssertEq(v: i32, boundQ: usize, reason: i32): bool {
  if (!simplexAssertLower(v, boundQ, false, reason)) return false;
  return simplexAssertUpper(v, boundQ, false, reason);
}

// Exact rational pivot swapping basic `leaveVar` (at row `pivRow`) with non-basic `enterVar`,
// simultaneously updating `beta[leaveVar] = newLeaveVal` and all dependent basic variables.
function pivotAndUpdate(pivRow: i32, leaveVar: i32, enterVar: i32, newLeaveVal: usize): void {
  statPivots++;
  const aPiv = tabGet(pivRow, enterVar);
  if (ratIsZero(aPiv)) unreachable();

  // 1. Update valuation beta[] using current column coefficients before modifying tableau
  const theta = deltaDivRat(deltaSub(newLeaveVal, getBeta(leaveVar)), aPiv);
  setBeta(leaveVar, newLeaveVal);
  setBeta(enterVar, deltaAddMul(getBeta(enterVar), Q_ONE, theta));
  for (let r = 0; r < numRows; r++) {
    if (r == pivRow) continue;
    const aCol = tabGet(r, enterVar);
    if (!ratIsZero(aCol)) {
      const bv = getBasicVar(r);
      setBeta(bv, deltaAddMul(getBeta(bv), aCol, theta));
    }
  }

  // 2. Transform pivot row:
  //    leaveVar = aPiv * enterVar + sum_{j != enterVar} a_j * x_j
  // => enterVar = (1 / aPiv) * leaveVar + sum_{j != enterVar} (-a_j / aPiv) * x_j
  const invPiv = ratInv(aPiv);
  const negInvPiv = ratNeg(invPiv);

  tabSet(pivRow, enterVar, Q_ZERO);
  tabSet(pivRow, leaveVar, invPiv);
  for (let j = 0; j < totalVars; j++) {
    if (j == enterVar || j == leaveVar) continue;
    const aj = tabGet(pivRow, j);
    if (!ratIsZero(aj)) {
      tabSet(pivRow, j, ratMul(aj, negInvPiv));
    }
  }

  // 3. Substitute new enterVar expression into every other row r != pivRow
  for (let r = 0; r < numRows; r++) {
    if (r == pivRow) continue;
    const c = tabGet(r, enterVar);
    if (ratIsZero(c)) continue;
    tabSet(r, enterVar, Q_ZERO);
    for (let j = 0; j < totalVars; j++) {
      const pj = tabGet(pivRow, j);
      if (!ratIsZero(pj)) {
        const cur = tabGet(r, j);
        tabSet(r, j, ratAdd(cur, ratMul(c, pj)));
      }
    }
  }

  // 4. Update basis bookkeeping
  store<i32>(basicVar + ((<usize>pivRow) << 2), enterVar);
  store<i32>(varRow + ((<usize>leaveVar) << 2), -1);
  store<i32>(varRow + ((<usize>enterVar) << 2), pivRow);
}

// Extract Farkas conflict explanation reasons from failing basic row `row`.
function recordRowConflict(row: i32, bv: i32, needLower: bool): void {
  conflictDirectVar = -1;
  conflictRow = row;
  conflictNeedLower = needLower;
  conflictLen = 0;

  const mainR = needLower ? getLowerReason(bv) : getUpperReason(bv);
  if (mainR >= 0) {
    store<i32>(conflictReasons + ((<usize>conflictLen) << 2), mainR);
    conflictLen++;
  }

  for (let j = 0; j < totalVars; j++) {
    const a = tabGet(row, j);
    const s = ratSign(a);
    if (s == 0) continue;
    // If needLower: a > 0 blocked by upper[j], a < 0 blocked by lower[j]
    // If !needLower (violated upper): a > 0 blocked by lower[j], a < 0 blocked by upper[j]
    const useUpper = needLower ? (s > 0) : (s < 0);
    const rId = useUpper ? getUpperReason(j) : getLowerReason(j);
    if (rId >= 0) {
      let dup = false;
      for (let k = 0; k < conflictLen; k++) {
        if (load<i32>(conflictReasons + ((<usize>k) << 2)) == rId) {
          dup = true;
          break;
        }
      }
      if (!dup) {
        store<i32>(conflictReasons + ((<usize>conflictLen) << 2), rId);
        conflictLen++;
      }
    }
  }
  statConflicts++;
}

// Dutertre-de Moura Dual Simplex feasibility check with Bland's anti-cycling rule.
// Returns true if SAT (valid delta-model in betaVec[]), false if UNSAT (Farkas certificate recorded).
export function simplexCheck(): bool {
  statChecks++;
  conflictDirectVar = -1;
  conflictRow = -1;
  conflictLen = 0;

  // Quick check for any direct bound contradiction on all variables
  for (let v = 0; v < totalVars; v++) {
    if (getHasLower(v) && getHasUpper(v) && deltaCmp(getLowerVal(v), getUpperVal(v)) > 0) {
      recordDirectConflict(v);
      return false;
    }
  }

  while (true) {
    // Bland's Rule: pick the violated basic variable with the SMALLEST variable index `leaveVar`
    let leaveRow: i32 = -1;
    let leaveVar: i32 = 0x7FFFFFFF;
    let violLower: bool = false;

    for (let r = 0; r < numRows; r++) {
      const bv = getBasicVar(r);
      if (bv >= leaveVar) continue;
      const val = getBeta(bv);
      if (getHasLower(bv) && deltaCmp(val, getLowerVal(bv)) < 0) {
        leaveRow = r;
        leaveVar = bv;
        violLower = true;
      } else if (getHasUpper(bv) && deltaCmp(val, getUpperVal(bv)) > 0) {
        leaveRow = r;
        leaveVar = bv;
        violLower = false;
      }
    }

    if (leaveRow < 0) {
      return true; // All basic and non-basic bounds satisfied -> SAT!
    }

    // Bland's Rule: find SMALLEST non-basic variable index `enterVar` that can repair `leaveVar`
    let enterVar: i32 = -1;
    if (violLower) {
      // Need to INCREASE leaveVar = sum_j a_j * x_j
      for (let j = 0; j < totalVars; j++) {
        if (getVarRow(j) >= 0) continue; // Only non-basic variables
        const a = tabGet(leaveRow, j);
        const s = ratSign(a);
        if (s > 0) {
          if (!getHasUpper(j) || deltaCmp(getBeta(j), getUpperVal(j)) < 0) {
            enterVar = j;
            break;
          }
        } else if (s < 0) {
          if (!getHasLower(j) || deltaCmp(getBeta(j), getLowerVal(j)) > 0) {
            enterVar = j;
            break;
          }
        }
      }
      if (enterVar < 0) {
        recordRowConflict(leaveRow, leaveVar, true);
        return false;
      }
      pivotAndUpdate(leaveRow, leaveVar, enterVar, getLowerVal(leaveVar));
    } else {
      // Need to DECREASE leaveVar = sum_j a_j * x_j
      for (let j = 0; j < totalVars; j++) {
        if (getVarRow(j) >= 0) continue;
        const a = tabGet(leaveRow, j);
        const s = ratSign(a);
        if (s < 0) {
          if (!getHasUpper(j) || deltaCmp(getBeta(j), getUpperVal(j)) < 0) {
            enterVar = j;
            break;
          }
        } else if (s > 0) {
          if (!getHasLower(j) || deltaCmp(getBeta(j), getLowerVal(j)) > 0) {
            enterVar = j;
            break;
          }
        }
      }
      if (enterVar < 0) {
        recordRowConflict(leaveRow, leaveVar, false);
        return false;
      }
      pivotAndUpdate(leaveRow, leaveVar, enterVar, getUpperVal(leaveVar));
    }
  }
}

// Project feasible infinitesimal delta-model betaVec[] into a concrete exact Q-model in modelQ[]!
// Returns the concrete strictly positive delta0 used.
export function simplexExtractModel(): usize {
  let delta0 = Q_ONE;
  for (let v = 0; v < totalVars; v++) {
    delta0 = deltaTightenConcrete(
      delta0,
      getBeta(v),
      getHasLower(v),
      getLowerVal(v),
      getHasUpper(v),
      getUpperVal(v)
    );
  }
  delta0 = deltaScaleHalf(delta0);
  if (ratSign(delta0) <= 0) unreachable();

  for (let v = 0; v < numOrigVars; v++) {
    const qv = deltaEval(getBeta(v), delta0);
    store<usize>(modelQ + ((<usize>v) << 2), qv);
  }
  return delta0;
}

@inline
export function simplexModelVar(v: i32): usize {
  return load<usize>(modelQ + ((<usize>v) << 2));
}

// Independently verify the UNSAT Farkas certificate in exact delta-rational arithmetic!
// Traps via unreachable() if the certificate does NOT mathematically prove infeasibility.
export function simplexVerifyUnsatCertificate(): void {
  if (conflictDirectVar >= 0) {
    const v = conflictDirectVar;
    if (!getHasLower(v) || !getHasUpper(v)) unreachable();
    if (deltaCmp(getLowerVal(v), getUpperVal(v)) <= 0) unreachable();
    return;
  }
  if (conflictRow < 0) unreachable();
  const r = conflictRow;
  const bv = getBasicVar(r);

  if (conflictNeedLower) {
    // Must prove: max_possible(sum_j a_{rj} * x_j) < lower[bv]
    if (!getHasLower(bv)) unreachable();
    let maxSum = D_ZERO;
    for (let j = 0; j < totalVars; j++) {
      const a = tabGet(r, j);
      const s = ratSign(a);
      if (s > 0) {
        if (!getHasUpper(j)) unreachable();
        maxSum = deltaAddMul(maxSum, a, getUpperVal(j));
      } else if (s < 0) {
        if (!getHasLower(j)) unreachable();
        maxSum = deltaAddMul(maxSum, a, getLowerVal(j));
      }
    }
    if (deltaCmp(maxSum, getLowerVal(bv)) >= 0) unreachable();
  } else {
    // Must prove: min_possible(sum_j a_{rj} * x_j) > upper[bv]
    if (!getHasUpper(bv)) unreachable();
    let minSum = D_ZERO;
    for (let j = 0; j < totalVars; j++) {
      const a = tabGet(r, j);
      const s = ratSign(a);
      if (s > 0) {
        if (!getHasLower(j)) unreachable();
        minSum = deltaAddMul(minSum, a, getLowerVal(j));
      } else if (s < 0) {
        if (!getHasUpper(j)) unreachable();
        minSum = deltaAddMul(minSum, a, getUpperVal(j));
      }
    }
    if (deltaCmp(minSum, getUpperVal(bv)) <= 0) unreachable();
  }
}
