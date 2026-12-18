import {
  efieldExpr,
  efieldName,
  exA,
  exB,
  exC,
  exD,
  exImm,
  exKind,
  exSpan,
  fieldName,
  fieldTy,
  lookupTvBound,
  lookupVar,
  memberTy,
  numFields,
  popBlame,
  popEnvTo,
  popTvEnvTo,
  pushBlame,
  pushField,
  pushTvBound,
  pushVar,
  recordFailure,
  resetSubMemo,
  tyA,
  tyB,
  tyC,
  tyKind,
  allocType,
} from "./arena";
import {
  ERR_BOUND_VIOLATION,
  ERR_FIELD_MISMATCH,
  ERR_MISSING_FIELD,
  ERR_NOT_FORALL,
  ERR_NOT_FUNC,
  ERR_NOT_RECORD,
  ERR_SUBTYPE,
  ERR_UNANN_LAM,
  ERR_UNBOUND_VAR,
  isSubtype,
  joinTypes,
} from "./subtype";
import {
  PRED_EQ_LIT,
  PRED_NONEMPTY,
  TY_BOOL,
  TY_BOT,
  TY_FORALL,
  TY_FUNC,
  TY_INT,
  TY_RECORD,
  TY_REFINED,
  TY_STR,
  TY_TOP,
  TY_UNION,
  TY_UNIT,
  TY_VAR,
  mkBool,
  mkBot,
  mkForAll,
  mkFunc,
  mkInt,
  mkRefined,
  mkStr,
  mkTop,
  mkUnion,
  mkUnit,
  substType,
} from "./types";

const BUF_REC_NAMES: usize = memory.data(32 * 4);
const BUF_REC_TYS: usize = memory.data(32 * 4);
// AST expression kinds
export const E_LIT_INT: i32 = 1;    // imm = int value
export const E_LIT_BOOL: i32 = 2;   // imm = 0|1
export const E_LIT_STR: i32 = 3;    // imm = len
export const E_LIT_UNIT: i32 = 4;
export const E_VAR: i32 = 5;        // a = varId
export const E_ANN: i32 = 6;        // a = expr, b = tyId
export const E_LAM: i32 = 7;        // a = paramVar, b = bodyExpr (unannotated -> check mode only!)
export const E_ANN_LAM: i32 = 8;    // a = paramVar, b = paramTy, c = bodyExpr
export const E_APP: i32 = 9;        // a = fnExpr, b = argExpr
export const E_TY_LAM: i32 = 10;    // a = tvId, b = boundTy, c = bodyExpr
export const E_TY_APP: i32 = 11;    // a = polyExpr, b = tyArg
export const E_RECORD: i32 = 12;    // a = efieldStart, b = efieldCount, c = depSelfVar (-1 if none)
export const E_PROJ: i32 = 13;      // a = recExpr, b = fieldNameId
export const E_IF: i32 = 14;        // a = condExpr, b = thenExpr, c = elseExpr
export const E_LET: i32 = 15;       // a = varId, b = valExpr, c = bodyExpr
export const E_CASE_INT: i32 = 16;  // a = scrutineeExpr, b = varId, c = intBranchExpr, d = otherBranchExpr

function unwrapVarBound(t: i32): i32 {
  let cur = t;
  let guard: i32 = 0;
  while (cur >= 0 && tyKind(cur) == TY_VAR && guard < 16) {
    const b = lookupTvBound(tyA(cur));
    if (b < 0) break;
    cur = b;
    guard++;
  }
  return cur;
}

// Narrow union type by keeping members matching (keepInt ? Int/RefinedInt : non-Int)
function filterUnionInt(ty: i32, keepInt: bool): i32 {
  const k = tyKind(ty);
  if (k == TY_INT || (k == TY_REFINED && tyKind(tyA(ty)) == TY_INT)) {
    return keepInt ? ty : mkBot();
  }
  if (k == TY_UNION) {
    const s = tyA(ty); const n = tyB(ty);
    let acc = mkBot();
    for (let i: i32 = 0; i < n; i++) {
      const m = filterUnionInt(memberTy(s + i), keepInt);
      if (tyKind(m) != TY_BOT) {
        acc = mkUnion(acc, m);
      }
    }
    return acc;
  }
  return keepInt ? mkBot() : ty;
}

export function synth(exprId: i32): i32 {
  const k = exKind(exprId);
  const sp = exSpan(exprId);

  switch (k) {
    case E_LIT_INT:
      return mkRefined(mkInt(), PRED_EQ_LIT, exImm(exprId));
    case E_LIT_BOOL:
      return mkBool();
    case E_LIT_STR:
      return exImm(exprId) > 0 ? mkRefined(mkStr(), PRED_NONEMPTY) : mkStr();
    case E_LIT_UNIT:
      return mkUnit();
    case E_VAR: {
      const t = lookupVar(exA(exprId));
      if (t < 0) {
        recordFailure(sp, mkTop(), mkBot(), ERR_UNBOUND_VAR);
        return -1;
      }
      return t;
    }
    case E_ANN: {
      const targetTy = exB(exprId);
      if (!check(exA(exprId), targetTy)) return -1;
      return targetTy;
    }
    case E_LAM: {
      // Unannotated lambda cannot synthesize without expected arrow type
      recordFailure(sp, mkTop(), mkBot(), ERR_UNANN_LAM);
      return -1;
    }
    case E_ANN_LAM: {
      const pv = exA(exprId);
      const pTy = exB(exprId);
      const prev = pushVar(pv, pTy);
      pushBlame(sp, pTy, pTy, ERR_SUBTYPE);
      const rTy = synth(exC(exprId));
      popBlame();
      popEnvTo(prev);
      if (rTy < 0) return -1;
      return mkFunc(pTy, rTy);
    }
    case E_APP: {
      const fnExpr = exA(exprId);
      const argExpr = exB(exprId);
      const fnTyRaw = synth(fnExpr);
      if (fnTyRaw < 0) return -1;
      const fnTy = unwrapVarBound(fnTyRaw);
      if (tyKind(fnTy) != TY_FUNC) {
        recordFailure(exSpan(fnExpr), mkFunc(mkBot(), mkTop()), fnTyRaw, ERR_NOT_FUNC);
        return -1;
      }
      const paramTy = tyA(fnTy);
      const retTy = tyB(fnTy);
      pushBlame(sp, paramTy, fnTyRaw, ERR_SUBTYPE);
      const ok = check(argExpr, paramTy);
      popBlame();
      return ok ? retTy : -1;
    }
    case E_TY_LAM: {
      const tv = exA(exprId);
      const bound = exB(exprId);
      const prevTv = pushTvBound(tv, bound);
      const bodyTy = synth(exC(exprId));
      popTvEnvTo(prevTv);
      if (bodyTy < 0) return -1;
      return mkForAll(tv, bound, bodyTy);
    }
    case E_TY_APP: {
      const polyTyRaw = synth(exA(exprId));
      if (polyTyRaw < 0) return -1;
      const polyTy = unwrapVarBound(polyTyRaw);
      if (tyKind(polyTy) != TY_FORALL) {
        recordFailure(exSpan(exA(exprId)), mkForAll(0, mkTop(), mkTop()), polyTyRaw, ERR_NOT_FORALL);
        return -1;
      }
      const tv = tyA(polyTy);
      const bound = tyB(polyTy);
      const body = tyC(polyTy);
      const tyArg = exB(exprId);
      resetSubMemo();
      pushBlame(sp, bound, tyArg, ERR_BOUND_VIOLATION);
      if (!isSubtype(tyArg, bound, sp, true)) {
        popBlame();
        recordFailure(sp, bound, tyArg, ERR_BOUND_VIOLATION);
        return -1;
      }
      popBlame();
      return substType(body, tv, tyArg);
    }
    case E_RECORD: {
      const eStart = exA(exprId);
      const eCount = exB(exprId);
      const depSelf = exC(exprId);

      // Synthesize fields sequentially; if depSelf >= 0, progressively build prefix record in context
      // Note: recursive E_RECORD inside E_RECORD isn't used in flat corpus, or save/restore via depth offset
      const baseEnv = depSelf >= 0 ? pushVar(depSelf, allocType(TY_RECORD, numFields, 0, depSelf)) : -1;

      for (let i: i32 = 0; i < eCount; i++) {
        const fname = efieldName(eStart + i);
        const fexpr = efieldExpr(eStart + i);
        const fty = synth(fexpr);
        if (fty < 0) {
          if (baseEnv >= 0) popEnvTo(baseEnv);
          return -1;
        }
        store<i32>(BUF_REC_NAMES + <usize>(i * 4), fname);
        store<i32>(BUF_REC_TYS + <usize>(i * 4), fty);
        if (depSelf >= 0) {
          const prefixStart = numFields;
          for (let j: i32 = 0; j <= i; j++) {
            pushField(load<i32>(BUF_REC_NAMES + <usize>(j * 4)), load<i32>(BUF_REC_TYS + <usize>(j * 4)));
          }
          popEnvTo(baseEnv);
          pushVar(depSelf, allocType(TY_RECORD, prefixStart, i + 1, depSelf));
        }
      }
      if (baseEnv >= 0) popEnvTo(baseEnv);
      const outStart = numFields;
      for (let i: i32 = 0; i < eCount; i++) {
        pushField(load<i32>(BUF_REC_NAMES + <usize>(i * 4)), load<i32>(BUF_REC_TYS + <usize>(i * 4)));
      }
      return allocType(TY_RECORD, outStart, eCount, depSelf);
    }
    case E_PROJ: {
      const recTyRaw = synth(exA(exprId));
      if (recTyRaw < 0) return -1;
      const recTy = unwrapVarBound(recTyRaw);
      if (tyKind(recTy) != TY_RECORD) {
        recordFailure(exSpan(exA(exprId)), mkTop(), recTyRaw, ERR_NOT_RECORD);
        return -1;
      }
      const targetName = exB(exprId);
      const fStart = tyA(recTy);
      const fCount = tyB(recTy);
      for (let i: i32 = 0; i < fCount; i++) {
        if (fieldName(fStart + i) == targetName) {
          return fieldTy(fStart + i);
        }
      }
      recordFailure(sp, recTyRaw, mkBot(), ERR_MISSING_FIELD);
      return -1;
    }
    case E_IF: {
      if (!check(exA(exprId), mkBool())) return -1;
      const t1 = synth(exB(exprId));
      if (t1 < 0) return -1;
      const t2 = synth(exC(exprId));
      if (t2 < 0) return -1;
      resetSubMemo();
      return joinTypes(t1, t2);
    }
    case E_LET: {
      const vTy = synth(exB(exprId));
      if (vTy < 0) return -1;
      const prev = pushVar(exA(exprId), vTy);
      const bodyTy = synth(exC(exprId));
      popEnvTo(prev);
      return bodyTy;
    }
    case E_CASE_INT: {
      const sTy = synth(exA(exprId));
      if (sTy < 0) return -1;
      const varId = exB(exprId);
      const intTy = filterUnionInt(sTy, true);
      const othTy = filterUnionInt(sTy, false);
      let res1 = mkBot();
      let res2 = mkBot();
      if (tyKind(intTy) != TY_BOT) {
        const p1 = pushVar(varId, intTy);
        res1 = synth(exC(exprId));
        popEnvTo(p1);
        if (res1 < 0) return -1;
      }
      if (tyKind(othTy) != TY_BOT) {
        const p2 = pushVar(varId, othTy);
        res2 = synth(exD(exprId));
        popEnvTo(p2);
        if (res2 < 0) return -1;
      }
      resetSubMemo();
      return joinTypes(res1, res2);
    }
    default:
      return -1;
  }
}

export function check(exprId: i32, expectedTy: i32): bool {
  const k = exKind(exprId);
  const sp = exSpan(exprId);
  const expK = tyKind(expectedTy);

  // Bidirectional check rule 1: unannotated lambda against Func type
  if (k == E_LAM && expK == TY_FUNC) {
    const pv = exA(exprId);
    const paramTy = tyA(expectedTy);
    const retTy = tyB(expectedTy);
    const prev = pushVar(pv, paramTy);
    pushBlame(sp, retTy, expectedTy, ERR_SUBTYPE);
    const ok = check(exB(exprId), retTy);
    popBlame();
    popEnvTo(prev);
    return ok;
  }

  // Bidirectional check rule 2: If-expression checked against expected type
  if (k == E_IF) {
    if (!check(exA(exprId), mkBool())) return false;
    pushBlame(sp, expectedTy, expectedTy, ERR_SUBTYPE);
    const ok = check(exB(exprId), expectedTy) && check(exC(exprId), expectedTy);
    popBlame();
    return ok;
  }

  // Bidirectional check rule 3: Let-expression checked against expected type
  if (k == E_LET) {
    const vTy = synth(exB(exprId));
    if (vTy < 0) return false;
    const prev = pushVar(exA(exprId), vTy);
    const ok = check(exC(exprId), expectedTy);
    popEnvTo(prev);
    return ok;
  }

  // Bidirectional check rule 4: Record literal checked against expected Record type (localized field blame!)
  if (k == E_RECORD && expK == TY_RECORD) {
    const eStart = exA(exprId);
    const eCount = exB(exprId);
    const fStart = tyA(expectedTy);
    const fCount = tyB(expectedTy);

    for (let i: i32 = 0; i < fCount; i++) {
      const reqName = fieldName(fStart + i);
      const reqTy = fieldTy(fStart + i);
      let foundExpr: i32 = -1;
      for (let j: i32 = 0; j < eCount; j++) {
        if (efieldName(eStart + j) == reqName) {
          foundExpr = efieldExpr(eStart + j);
          break;
        }
      }
      if (foundExpr < 0) {
        recordFailure(sp, expectedTy, mkBot(), ERR_MISSING_FIELD);
        return false;
      }
      pushBlame(exSpan(foundExpr), reqTy, expectedTy, ERR_FIELD_MISMATCH);
      if (!check(foundExpr, reqTy)) {
        popBlame();
        return false;
      }
      popBlame();
    }
    return true;
  }

  // Bidirectional check rule 5: Type-abstraction checked against ForAll
  if (k == E_TY_LAM && expK == TY_FORALL) {
    const tv = exA(exprId);
    const bound = exB(exprId);
    const expBound = tyB(expectedTy);
    resetSubMemo();
    if (!isSubtype(expBound, bound, sp, true)) {
      recordFailure(sp, expBound, bound, ERR_BOUND_VIOLATION);
      return false;
    }
    const prevTv = pushTvBound(tv, expBound);
    const renamedBody = substType(tyC(expectedTy), tyA(expectedTy), allocType(TY_VAR, tv));
    const ok = check(exC(exprId), renamedBody);
    popTvEnvTo(prevTv);
    return ok;
  }

  // Fallback subsumption rule: synth(e) <: expectedTy
  const actualTy = synth(exprId);
  if (actualTy < 0) return false;
  resetSubMemo();
  pushBlame(sp, expectedTy, actualTy, ERR_SUBTYPE);
  const subOk = isSubtype(actualTy, expectedTy, sp, true);
  popBlame();
  return subOk;
}
