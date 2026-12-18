import {
  TY_NONE,
  TY_CONCRETE,
  TY_VAR,
  TY_FUNDAMENTAL,
  TY_GENERIC,
  TY_TUPLE,
  termKind,
  termA,
  termB,
  termC,
  termD,
  mkTerm,
  traitCrate,
  numImpls,
  implCrate,
  implTrait,
  implSelf,
  implArg,
  implIsNeg,
  implMarkerReq,
} from "./types";

const MAX_VARS: i32 = 128;
const SUBST_BUF: usize = memory.data(MAX_VARS * 4);
const SUBST_SAVE_BUF: usize = memory.data(MAX_VARS * 4);

function resetSubst(): void {
  for (let i = 0; i < MAX_VARS; i++) {
    store<i32>(SUBST_BUF + (<usize>i) * 4, TY_NONE);
  }
}

@inline
function getSubst(v: i32): i32 {
  return load<i32>(SUBST_BUF + (<usize>v) * 4);
}

@inline
function setSubst(v: i32, term: i32): void {
  store<i32>(SUBST_BUF + (<usize>v) * 4, term);
}

// Alpha-clone a type term shifting TY_VAR indices by `varOffset`
export function cloneWithVarOffset(term: i32, varOffset: i32): i32 {
  if (term == TY_NONE) return TY_NONE;
  const k = termKind(term);
  if (k == TY_CONCRETE) return term;
  if (k == TY_VAR) return mkTerm(TY_VAR, termA(term) + varOffset, TY_NONE, TY_NONE, TY_NONE);
  if (k == TY_FUNDAMENTAL) {
    return mkTerm(TY_FUNDAMENTAL, termA(term), cloneWithVarOffset(termB(term), varOffset), TY_NONE, TY_NONE);
  }
  if (k == TY_GENERIC) {
    return mkTerm(
      TY_GENERIC,
      termA(term),
      termB(term),
      cloneWithVarOffset(termC(term), varOffset),
      cloneWithVarOffset(termD(term), varOffset)
    );
  }
  if (k == TY_TUPLE) {
    return mkTerm(
      TY_TUPLE,
      cloneWithVarOffset(termA(term), varOffset),
      cloneWithVarOffset(termB(term), varOffset),
      TY_NONE,
      TY_NONE
    );
  }
  return TY_NONE;
}

function resolve(term: i32): i32 {
  let cur = term;
  let guard: i32 = 0;
  while (cur != TY_NONE && termKind(cur) == TY_VAR && guard < MAX_VARS) {
    const bound = getSubst(termA(cur));
    if (bound == TY_NONE) break;
    cur = bound;
    guard++;
  }
  return cur;
}

function occursIn(varId: i32, term: i32): bool {
  const t = resolve(term);
  if (t == TY_NONE) return false;
  const k = termKind(t);
  if (k == TY_VAR) return termA(t) == varId;
  if (k == TY_CONCRETE) return false;
  if (k == TY_FUNDAMENTAL) return occursIn(varId, termB(t));
  if (k == TY_GENERIC) return occursIn(varId, termC(t)) || occursIn(varId, termD(t));
  if (k == TY_TUPLE) return occursIn(varId, termA(t)) || occursIn(varId, termB(t));
  return false;
}

// Robinson unification with occurs-check
export function unify(t1: i32, t2: i32): bool {
  const a = resolve(t1);
  const b = resolve(t2);
  if (a == TY_NONE && b == TY_NONE) return true;
  if (a == TY_NONE || b == TY_NONE) return false;
  if (a == b) return true;

  const ka = termKind(a);
  const kb = termKind(b);

  if (ka == TY_VAR) {
    const va = termA(a);
    if (kb == TY_VAR && termA(b) == va) return true;
    if (occursIn(va, b)) return false;
    setSubst(va, b);
    return true;
  }
  if (kb == TY_VAR) {
    const vb = termA(b);
    if (occursIn(vb, a)) return false;
    setSubst(vb, a);
    return true;
  }

  if (ka != kb) return false;

  if (ka == TY_CONCRETE) {
    return termA(a) == termA(b) && termB(a) == termB(b);
  }
  if (ka == TY_FUNDAMENTAL) {
    return termA(a) == termA(b) && unify(termB(a), termB(b));
  }
  if (ka == TY_GENERIC) {
    if (termA(a) != termA(b) || termB(a) != termB(b)) return false;
    return unify(termC(a), termC(b)) && unify(termD(a), termD(b));
  }
  if (ka == TY_TUPLE) {
    return unify(termA(a), termA(b)) && unify(termB(a), termB(b));
  }
  return false;
}

// RFC 2451 Orphan Rule Check:
// Returns 1 if local type found before any uncovered type param, -1 if uncovered param found first, 0 if all foreign concrete
function orphanScan(term: i32, curCrate: i32): i32 {
  if (term == TY_NONE) return 0;
  const k = termKind(term);
  if (k == TY_VAR) {
    return -1; // Uncovered type parameter!
  }
  if (k == TY_CONCRETE) {
    return termA(term) == curCrate ? 1 : 0;
  }
  if (k == TY_FUNDAMENTAL) {
    // Fundamental wrappers (&T, Box<T>, Pin<T>) are transparent for orphan checking
    return orphanScan(termB(term), curCrate);
  }
  if (k == TY_GENERIC) {
    // If constructor itself is local to curCrate, it covers all inner params!
    if (termA(term) == curCrate) return 1;
    const r0 = orphanScan(termC(term), curCrate);
    if (r0 != 0) return r0;
    return orphanScan(termD(term), curCrate);
  }
  if (k == TY_TUPLE) {
    // Tuples are never local to downstream crates
    const r0 = orphanScan(termA(term), curCrate);
    if (r0 != 0) return r0;
    return orphanScan(termB(term), curCrate);
  }
  return 0;
}

export function checkOrphanRule(implId: i32): bool {
  const cId = implCrate(implId);
  const tId = implTrait(implId);
  if (traitCrate(tId) == cId) return true; // Local trait always allowed

  // Traverse [selfTerm, argTerm] left-to-right
  const rSelf = orphanScan(implSelf(implId), cId);
  if (rSelf == 1) return true;
  if (rSelf == -1) return false;

  const rArg = orphanScan(implArg(implId), cId);
  return rArg == 1;
}

// Check if a negative impl `!markerTrait` proves disjointness between unified self and a marker-bounded impl
function isNegatedForSubst(markerTrait: i32, targetTerm: i32): bool {
  if (markerTrait < 0) return false;
  // Save current substitution
  for (let i = 0; i < MAX_VARS; i++) {
    store<i32>(SUBST_SAVE_BUF + (<usize>i) * 4, getSubst(i));
  }

  let matched = false;
  for (let k = 0; k < numImpls; k++) {
    if (implIsNeg(k) == 1 && implTrait(k) == markerTrait) {
      // Restore subst and test if negative impl covers targetTerm
      for (let i = 0; i < MAX_VARS; i++) {
        setSubst(i, load<i32>(SUBST_SAVE_BUF + (<usize>i) * 4));
      }
      const negSelf = cloneWithVarOffset(implSelf(k), 96);
      if (unify(targetTerm, negSelf)) {
        matched = true;
        break;
      }
    }
  }

  // Restore substitution
  for (let i = 0; i < MAX_VARS; i++) {
    setSubst(i, load<i32>(SUBST_SAVE_BUF + (<usize>i) * 4));
  }
  return matched;
}

export function checkOverlap(implA: i32, implB: i32): bool {
  if (implTrait(implA) != implTrait(implB)) return false;
  if (implIsNeg(implA) == 1 || implIsNeg(implB) == 1) return false;

  resetSubst();
  const sA = cloneWithVarOffset(implSelf(implA), 0);
  const aA = cloneWithVarOffset(implArg(implA), 0);
  const sB = cloneWithVarOffset(implSelf(implB), 48);
  const aB = cloneWithVarOffset(implArg(implB), 48);

  if (!unify(sA, sB) || !unify(aA, aB)) {
    return false; // Headers do not unify -> disjoint
  }

  // Check negative-impl marker disjointness:
  // If implA requires marker M1 (e.g. T: Send) and the unified type matches `!M1` -> disjoint!
  const mA = implMarkerReq(implA);
  const mB = implMarkerReq(implB);
  if (mA >= 0 && isNegatedForSubst(mA, sA)) return false;
  if (mB >= 0 && isNegatedForSubst(mB, sB)) return false;

  return true; // Genuine overlap conflict!
}
