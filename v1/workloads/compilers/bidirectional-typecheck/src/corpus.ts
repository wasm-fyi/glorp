import {
  allocExpr,
  allocType,
  clearDiag,
  diagReason,
  diagSpan,
  diagStackHash,
  numEFields,
  numFields,
  pushEField,
  pushField,
  resetAllPools,
} from "./arena";
import {
  E_ANN,
  E_ANN_LAM,
  E_APP,
  E_CASE_INT,
  E_IF,
  E_LAM,
  E_LET,
  E_LIT_BOOL,
  E_LIT_INT,
  E_LIT_STR,
  E_PROJ,
  E_RECORD,
  E_TY_APP,
  E_TY_LAM,
  E_VAR,
  check,
  synth,
} from "./checker";
import {
  ERR_MISSING_FIELD,
  ERR_REFINEMENT,
  isSubtype,
  joinTypes,
  meetTypes,
} from "./subtype";
import {
  PRED_NONNEG,
  PRED_POS,
  PRED_RANGE,
  TY_RECORD,
  hashType,
  mkBool,
  mkForAll,
  mkFunc,
  mkInt,
  mkRefined,
  mkStr,
  mkUnion,
  mkVar,
  resetFreshTv,
} from "./types";

function mkRecTy1(n0: i32, t0: i32): i32 {
  const s = numFields;
  pushField(n0, t0);
  return allocType(TY_RECORD, s, 1, -1);
}

function mkRecTy2(n0: i32, t0: i32, n1: i32, t1: i32): i32 {
  const s = numFields;
  pushField(n0, t0);
  pushField(n1, t1);
  return allocType(TY_RECORD, s, 2, -1);
}

function mkRecExpr1(span: i32, n0: i32, e0: i32): i32 {
  const s = numEFields;
  pushEField(n0, e0);
  return allocExpr(E_RECORD, span, s, 1, -1);
}

function mkRecExpr2(span: i32, n0: i32, e0: i32, n1: i32, e1: i32, depSelf: i32 = -1): i32 {
  const s = numEFields;
  pushEField(n0, e0);
  pushEField(n1, e1);
  return allocExpr(E_RECORD, span, s, 2, depSelf);
}

export function runLatticeAndSubtypingTests(): u64 {
  resetAllPools();
  resetFreshTv();
  let h: u64 = 14695981039346656037;

  const tInt = mkInt();
  const tBool = mkBool();
  const tStr = mkStr();
  const tPos = mkRefined(tInt, PRED_POS);
  const tNonNeg = mkRefined(tInt, PRED_NONNEG);
  const tR1 = mkRefined(tInt, PRED_RANGE, 1, 10);
  const tR2 = mkRefined(tInt, PRED_RANGE, 0, 20);

  if (!isSubtype(tPos, tNonNeg, 1, false)) return 0;
  if (!isSubtype(tR1, tPos, 2, false)) return 0;
  if (!isSubtype(tR1, tR2, 3, false)) return 0;
  if (isSubtype(tNonNeg, tPos, 4, false)) return 0;

  // Record width + depth subtyping
  const recSub = mkRecTy2(1, tPos, 2, tStr);
  const recSup = mkRecTy1(1, tNonNeg);
  if (!isSubtype(recSub, recSup, 5, false)) return 0;

  // Contravariant arrow subtyping: (NonNeg -> Pos) <: (Pos -> Int)
  const fSub = mkFunc(tNonNeg, tPos);
  const fSup = mkFunc(tPos, tInt);
  if (!isSubtype(fSub, fSup, 6, false)) return 0;
  if (isSubtype(fSup, fSub, 7, false)) return 0;

  // Lattice join & meet
  const u1 = joinTypes(tPos, tBool);
  const jRec = joinTypes(recSub, recSup);
  const mFun = meetTypes(fSub, fSup);
  h = (h ^ hashType(u1) ^ hashType(jRec) ^ hashType(mFun)) * 1099511628211;
  return h;
}

// Valid higher-rank polymorphic record & occurrence-typed union program
export function runValidProgram(round: i32): u64 {
  resetAllPools();
  resetFreshTv();
  clearDiag();

  const TV_X: i32 = 10;
  const F_TAG: i32 = 1;
  const F_VAL: i32 = 2;
  const V_POLY: i32 = 100;
  const V_R: i32 = 101;
  const V_CB: i32 = 102;
  const V_X: i32 = 103;
  const V_SELF: i32 = 104;

  const tInt = mkInt();
  const tPos = mkRefined(tInt, PRED_POS);
  const tNonNeg = mkRefined(tInt, PRED_NONNEG);

  // Bound: { tag: NonNeg }
  const recBound = mkRecTy1(F_TAG, tNonNeg);

  // poly = /\(X <: { tag: NonNeg }). \(r: X) -> r.tag
  const polyExpr = allocExpr(E_TY_LAM, 10, TV_X, recBound,
    allocExpr(E_ANN_LAM, 11, V_R, mkVar(TV_X),
      allocExpr(E_PROJ, 12, allocExpr(E_VAR, 13, V_R), F_TAG)));

  // recVal = { tag: round + 1, val: (if (round&1)==0 then 42 else "ok") }
  const recLit = mkRecExpr2(
    25,
    F_TAG,
    allocExpr(E_LIT_INT, 20, 0, 0, 0, 0, round + 1),
    F_VAL,
    allocExpr(E_IF, 21,
      allocExpr(E_LIT_BOOL, 22, 0, 0, 0, 0, round & 1),
      allocExpr(E_LIT_INT, 23, 0, 0, 0, 0, 42),
      allocExpr(E_LIT_STR, 24, 0, 0, 0, 0, 2)),
    V_SELF
  );

  // Expected type for recLit: { tag: Pos, val: Int | Str }
  const expRecTy = mkRecTy2(F_TAG, tPos, F_VAL, mkUnion(tInt, mkStr()));

  // Higher-rank callback cb : (forall X <: {tag: NonNeg}. X -> NonNeg) -> NonNeg
  // Checked in bidirectional mode with unannotated lambda!
  const cbTy = mkFunc(mkForAll(TV_X, recBound, mkFunc(mkVar(TV_X), tNonNeg)), tNonNeg);
  const annRec = allocExpr(E_ANN, 30, recLit, expRecTy);
  const cbLam = allocExpr(E_LAM, 31, V_POLY,
    allocExpr(E_APP, 32,
      allocExpr(E_TY_APP, 33, allocExpr(E_VAR, 34, V_POLY), expRecTy),
      annRec));
  const annCb = allocExpr(E_ANN, 35, cbLam, cbTy);

  // Combine with occurrence typing over union (Int | Bool)
  const branchUnion = allocExpr(E_IF, 40,
    allocExpr(E_LIT_BOOL, 41, 0, 0, 0, 0, round & 1),
    allocExpr(E_APP, 42, annCb, polyExpr),
    allocExpr(E_LIT_BOOL, 43, 0, 0, 0, 0, 1));
  const caseExpr = allocExpr(E_CASE_INT, 44, branchUnion, V_X,
    allocExpr(E_VAR, 45, V_X),
    allocExpr(E_LIT_INT, 46, 0, 0, 0, 0, 7));

  const root = allocExpr(E_LET, 50, V_CB, annCb, caseExpr);
  const resTy = synth(root);
  if (resTy < 0) return 0;
  if (!isSubtype(resTy, tNonNeg, 51, false)) return 0;
  return hashType(resTy);
}

// Intentionally ill-typed programs that MUST trigger exact localized blame spans & error codes
export function runBlameDiagnosticsTests(): u64 {
  let h: u64 = 14695981039346656037;

  // Case 1: Nested record field refinement failure (0 passed where Pos expected at span 701)
  {
    resetAllPools();
    resetFreshTv();
    clearDiag();
    const expRec = mkRecTy2(1, mkInt(), 2, mkRefined(mkInt(), PRED_POS));
    const badRec = mkRecExpr2(702,
      1, allocExpr(E_LIT_INT, 700, 0, 0, 0, 0, 9),
      2, allocExpr(E_LIT_INT, 701, 0, 0, 0, 0, 0));

    if (check(badRec, expRec)) return 0;
    if (diagSpan != 701 || diagReason != ERR_REFINEMENT) return 0;
    h = (h ^ <u64>diagSpan ^ (<u64>diagReason << 16) ^ diagStackHash) * 1099511628211;
  }

  // Case 2: Type application violating ForAll bound (missing field at span 802)
  {
    resetAllPools();
    resetFreshTv();
    clearDiag();
    const bound = mkRecTy1(1, mkInt());
    const polyFn = allocExpr(E_TY_LAM, 800, 10, bound, allocExpr(E_LIT_INT, 801, 0, 0, 0, 0, 1));
    const badArgTy = mkBool();
    const badApp = allocExpr(E_TY_APP, 802, polyFn, badArgTy);

    if (synth(badApp) >= 0) return 0;
    if (diagSpan != 802) return 0;
    h = (h ^ <u64>diagSpan ^ (<u64>diagReason << 16) ^ diagStackHash) * 1099511628211;
  }

  // Case 3: Missing required field in record check (span 902)
  {
    resetAllPools();
    resetFreshTv();
    clearDiag();
    const expRec = mkRecTy2(1, mkInt(), 2, mkBool());
    const smallRec = mkRecExpr1(902, 1, allocExpr(E_LIT_INT, 901, 0, 0, 0, 0, 5));

    if (check(smallRec, expRec)) return 0;
    if (diagSpan != 902 || diagReason != ERR_MISSING_FIELD) return 0;
    h = (h ^ <u64>diagSpan ^ (<u64>diagReason << 16) ^ diagStackHash) * 1099511628211;
  }

  // Case 4: Contravariant callback mismatch (span 950)
  {
    resetAllPools();
    resetFreshTv();
    clearDiag();
    // Expects (Pos -> Int) -> Int, given (NonNeg -> Int) -> Int:
    // Because (Pos -> Int) is NOT <: (NonNeg -> Int), double-contravariance rejects this!
    const tInt = mkInt();
    const tPos = mkRefined(tInt, PRED_POS);
    const tNonNeg = mkRefined(tInt, PRED_NONNEG);
    const expTy = mkFunc(mkFunc(tPos, tInt), tInt);
    const givenFn = allocExpr(E_ANN_LAM, 950, 1, mkFunc(tNonNeg, tInt),
      allocExpr(E_LIT_INT, 951, 0, 0, 0, 0, 1));
    if (check(givenFn, expTy)) return 0;
    if (diagSpan != 950 || diagReason != ERR_REFINEMENT) return 0;
    h = (h ^ <u64>diagSpan ^ (<u64>diagReason << 16) ^ diagStackHash) * 1099511628211;
  }

  return h;
}
