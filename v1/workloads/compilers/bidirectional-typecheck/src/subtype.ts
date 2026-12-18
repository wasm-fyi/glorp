import {
  blameDepth,
  diagSpan,
  fieldName,
  fieldTy,
  lookupSubMemo,
  lookupTvBound,
  memberTy,
  popBlame,
  popTvEnvTo,
  pushBlame,
  pushField,
  pushSubMemo,
  pushTvBound,
  recordFailure,
  setSubMemo,
  subMemoLen,
  tyA,
  tyB,
  tyC,
  tyD,
  tyKind,
  allocType,
  numFields,
} from "./arena";
import {
  PRED_EQ_LIT,
  PRED_NONEMPTY,
  PRED_NONNEG,
  PRED_POS,
  PRED_RANGE,
  TY_BOOL,
  TY_BOT,
  TY_FORALL,
  TY_FUNC,
  TY_INT,
  TY_INTER,
  TY_RECORD,
  TY_REFINED,
  TY_STR,
  TY_TOP,
  TY_UNION,
  TY_UNIT,
  TY_VAR,
  freshTv,
  mkBot,
  mkFunc,
  mkTop,
  mkUnion,
  mkInter,
  mkVar,
  substType,
  typeEquals,
} from "./types";

// Blame reason codes
export const ERR_SUBTYPE: i32 = 1;
export const ERR_UNBOUND_VAR: i32 = 2;
export const ERR_NOT_FUNC: i32 = 3;
export const ERR_NOT_RECORD: i32 = 4;
export const ERR_MISSING_FIELD: i32 = 5;
export const ERR_FIELD_MISMATCH: i32 = 6;
export const ERR_UNANN_LAM: i32 = 7;
export const ERR_NOT_FORALL: i32 = 8;
export const ERR_BOUND_VIOLATION: i32 = 9;
export const ERR_REFINEMENT: i32 = 10;
export const ERR_UNION_EXHAUST: i32 = 11;

function predImplies(subKind: i32, subC: i32, subD: i32, supKind: i32, supC: i32, supD: i32): bool {
  if (subKind == supKind && subC == supC && subD == supD) return true;
  if (subKind == PRED_EQ_LIT) {
    if (supKind == PRED_POS) return subC > 0;
    if (supKind == PRED_NONNEG) return subC >= 0;
    if (supKind == PRED_RANGE) return subC >= supC && subC <= supD;
    return false;
  }
  if (subKind == PRED_POS && supKind == PRED_NONNEG) return true;
  if (subKind == PRED_RANGE) {
    if (supKind == PRED_POS) return subC > 0;
    if (supKind == PRED_NONNEG) return subC >= 0;
    if (supKind == PRED_RANGE) return subC >= supC && subD <= supD;
  }
  return false;
}

export function isSubtype(sub: i32, sup: i32, spanId: i32, recordBlame: bool = true): bool {
  if (sub == sup) return true;
  const kSub = tyKind(sub);
  const kSup = tyKind(sup);
  if (kSub == TY_BOT || kSup == TY_TOP) return true;
  if (kSub == TY_TOP || kSup == TY_BOT) {
    if (recordBlame) recordFailure(spanId, sup, sub, ERR_SUBTYPE);
    return false;
  }

  const memo = lookupSubMemo(sub, sup);
  if (memo == 1 || memo == 2) return true;
  if (memo == 0) {
    if (recordBlame) recordFailure(spanId, sup, sub, ERR_SUBTYPE);
    return false;
  }

  const memoIdx = pushSubMemo(sub, sup, 2);
  let ok = false;

  // Union on left: every member must be <: sup
  if (kSub == TY_UNION) {
    ok = true;
    const s = tyA(sub); const n = tyB(sub);
    for (let i: i32 = 0; i < n; i++) {
      pushBlame(spanId, sup, memberTy(s + i), ERR_SUBTYPE);
      if (!isSubtype(memberTy(s + i), sup, spanId, recordBlame)) {
        ok = false;
        popBlame();
        break;
      }
      popBlame();
    }
    setSubMemo(memoIdx, ok ? 1 : 0);
    return ok;
  }

  // Intersection on right: sub must be <: every member
  if (kSup == TY_INTER) {
    ok = true;
    const s = tyA(sup); const n = tyB(sup);
    for (let i: i32 = 0; i < n; i++) {
      pushBlame(spanId, memberTy(s + i), sub, ERR_SUBTYPE);
      if (!isSubtype(sub, memberTy(s + i), spanId, recordBlame)) {
        ok = false;
        popBlame();
        break;
      }
      popBlame();
    }
    setSubMemo(memoIdx, ok ? 1 : 0);
    return ok;
  }

  // Union on right: sub <: at least one member (probe silently, emit blame only if all fail)
  if (kSup == TY_UNION) {
    const s = tyA(sup); const n = tyB(sup);
    for (let i: i32 = 0; i < n; i++) {
      if (isSubtype(sub, memberTy(s + i), spanId, false)) {
        setSubMemo(memoIdx, 1);
        return true;
      }
    }
    setSubMemo(memoIdx, 0);
    if (recordBlame) recordFailure(spanId, sup, sub, ERR_UNION_EXHAUST);
    return false;
  }

  // Intersection on left: at least one member <: sup
  if (kSub == TY_INTER) {
    const s = tyA(sub); const n = tyB(sub);
    for (let i: i32 = 0; i < n; i++) {
      if (isSubtype(memberTy(s + i), sup, spanId, false)) {
        setSubMemo(memoIdx, 1);
        return true;
      }
    }
    setSubMemo(memoIdx, 0);
    if (recordBlame) recordFailure(spanId, sup, sub, ERR_SUBTYPE);
    return false;
  }

  // Refinement subtyping
  if (kSub == TY_REFINED && kSup == TY_REFINED) {
    ok = isSubtype(tyA(sub), tyA(sup), spanId, recordBlame) &&
         predImplies(tyB(sub), tyC(sub), tyD(sub), tyB(sup), tyC(sup), tyD(sup));
    if (!ok && recordBlame) recordFailure(spanId, sup, sub, ERR_REFINEMENT);
    setSubMemo(memoIdx, ok ? 1 : 0);
    return ok;
  }
  if (kSub == TY_REFINED) {
    ok = isSubtype(tyA(sub), sup, spanId, recordBlame);
    setSubMemo(memoIdx, ok ? 1 : 0);
    return ok;
  }
  if (kSup == TY_REFINED) {
    // Unrefined base cannot generally satisfy a refinement unless base is Bot
    setSubMemo(memoIdx, 0);
    if (recordBlame) recordFailure(spanId, sup, sub, ERR_REFINEMENT);
    return false;
  }

  // Type variable on left: X <: sup if X == sup or upper_bound(X) <: sup
  if (kSub == TY_VAR) {
    if (kSup == TY_VAR && tyA(sub) == tyA(sup)) {
      setSubMemo(memoIdx, 1);
      return true;
    }
    const bound = lookupTvBound(tyA(sub));
    if (bound >= 0) {
      ok = isSubtype(bound, sup, spanId, recordBlame);
      setSubMemo(memoIdx, ok ? 1 : 0);
      return ok;
    }
    setSubMemo(memoIdx, 0);
    if (recordBlame) recordFailure(spanId, sup, sub, ERR_SUBTYPE);
    return false;
  }

  // Same-kind structural rules
  if (kSub == kSup) {
    switch (kSub) {
      case TY_INT:
      case TY_BOOL:
      case TY_STR:
      case TY_UNIT:
        ok = true;
        break;
      case TY_FUNC: {
        pushBlame(spanId, sup, sub, ERR_SUBTYPE);
        const domOk = isSubtype(tyA(sup), tyA(sub), spanId, recordBlame);
        const codOk = domOk ? isSubtype(tyB(sub), tyB(sup), spanId, recordBlame) : false;
        popBlame();
        ok = domOk && codOk;
        break;
      }
      case TY_RECORD: {
        const sSub = tyA(sub); const cSub = tyB(sub);
        const sSup = tyA(sup); const cSup = tyB(sup);
        ok = true;
        for (let i: i32 = 0; i < cSup; i++) {
          const reqName = fieldName(sSup + i);
          const reqTy = fieldTy(sSup + i);
          let foundIdx: i32 = -1;
          for (let j: i32 = 0; j < cSub; j++) {
            if (fieldName(sSub + j) == reqName) { foundIdx = j; break; }
          }
          if (foundIdx < 0) {
            ok = false;
            if (recordBlame) recordFailure(spanId, sup, sub, ERR_MISSING_FIELD);
            break;
          }
          const actTy = fieldTy(sSub + foundIdx);
          pushBlame(spanId, reqTy, actTy, ERR_FIELD_MISMATCH);
          if (!isSubtype(actTy, reqTy, spanId, recordBlame)) {
            ok = false;
            popBlame();
            break;
          }
          popBlame();
        }
        break;
      }
      case TY_FORALL: {
        // Kernel higher-rank bounded quantification: B1 == B2 (or B2 <: B1) & T1[X:=Z] <: T2[Y:=Z]
        const bSub = tyB(sub);
        const bSup = tyB(sup);
        if (!isSubtype(bSup, bSub, spanId, recordBlame)) {
          ok = false;
          break;
        }
        const z = freshTv();
        const zTy = mkVar(z);
        const prevTv = pushTvBound(z, bSup);
        const t1 = substType(tyC(sub), tyA(sub), zTy);
        const t2 = substType(tyC(sup), tyA(sup), zTy);
        ok = isSubtype(t1, t2, spanId, recordBlame);
        popTvEnvTo(prevTv);
        break;
      }
      default:
        ok = false;
    }
  } else {
    ok = false;
    if (recordBlame) recordFailure(spanId, sup, sub, ERR_SUBTYPE);
  }

  setSubMemo(memoIdx, ok ? 1 : 0);
  return ok;
}

export function joinTypes(a: i32, b: i32): i32 {
  if (isSubtype(a, b, -1, false)) return b;
  if (isSubtype(b, a, -1, false)) return a;
  if (tyKind(a) == TY_FUNC && tyKind(b) == TY_FUNC) {
    return mkFunc(meetTypes(tyA(a), tyA(b)), joinTypes(tyB(a), tyB(b)));
  }
  if (tyKind(a) == TY_RECORD && tyKind(b) == TY_RECORD) {
    const sa = tyA(a); const ca = tyB(a);
    const sb = tyA(b); const cb = tyB(b);
    const commonStart = numFields;
    let commonCount: i32 = 0;
    for (let i: i32 = 0; i < ca; i++) {
      const fn = fieldName(sa + i);
      for (let j: i32 = 0; j < cb; j++) {
        if (fieldName(sb + j) == fn) {
          pushField(fn, joinTypes(fieldTy(sa + i), fieldTy(sb + j)));
          commonCount++;
          break;
        }
      }
    }
    if (commonCount > 0) {
      return allocType(TY_RECORD, commonStart, commonCount, -1);
    }
  }
  return mkUnion(a, b);
}

export function meetTypes(a: i32, b: i32): i32 {
  if (isSubtype(a, b, -1, false)) return a;
  if (isSubtype(b, a, -1, false)) return b;
  if (tyKind(a) == TY_FUNC && tyKind(b) == TY_FUNC) {
    return mkFunc(joinTypes(tyA(a), tyA(b)), meetTypes(tyB(a), tyB(b)));
  }
  if (tyKind(a) == TY_REFINED && tyKind(b) == TY_REFINED && typeEquals(tyA(a), tyA(b))) {
    return mkInter(a, b);
  }
  return mkInter(a, b);
}
