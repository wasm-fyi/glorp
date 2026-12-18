import {
  allocType,
  fieldName,
  fieldTy,
  memberTy,
  numFields,
  numMembers,
  pushField,
  pushMember,
  tyA,
  tyB,
  tyC,
  tyD,
  tyKind,
} from "./arena";

// Type kinds
export const TY_TOP: i32 = 0;
export const TY_BOT: i32 = 1;
export const TY_INT: i32 = 2;
export const TY_BOOL: i32 = 3;
export const TY_STR: i32 = 4;
export const TY_UNIT: i32 = 5;
export const TY_VAR: i32 = 6;     // a = tvId
export const TY_FUNC: i32 = 7;    // a = paramTy, b = retTy
export const TY_RECORD: i32 = 8;  // a = fieldStart, b = fieldCount, c = depSelfVarId (-1 if none)
export const TY_UNION: i32 = 9;   // a = memberStart, b = memberCount
export const TY_INTER: i32 = 10;  // a = memberStart, b = memberCount
export const TY_FORALL: i32 = 11; // a = tvId, b = boundTy, c = bodyTy
export const TY_REFINED: i32 = 12;// a = baseTy, b = predKind, c = lo/val, d = hi

// Refinement predicate kinds
export const PRED_EQ_LIT: i32 = 1;   // x == c
export const PRED_POS: i32 = 2;      // x > 0
export const PRED_NONNEG: i32 = 3;   // x >= 0
export const PRED_RANGE: i32 = 4;    // c <= x <= d
export const PRED_NONEMPTY: i32 = 5; // string len > 0

let freshTvCounter: i32 = 500;

export function resetFreshTv(): void {
  freshTvCounter = 500;
}

export function freshTv(): i32 {
  return freshTvCounter++;
}

export function mkTop(): i32 { return allocType(TY_TOP); }
export function mkBot(): i32 { return allocType(TY_BOT); }
export function mkInt(): i32 { return allocType(TY_INT); }
export function mkBool(): i32 { return allocType(TY_BOOL); }
export function mkStr(): i32 { return allocType(TY_STR); }
export function mkUnit(): i32 { return allocType(TY_UNIT); }
export function mkVar(tvId: i32): i32 { return allocType(TY_VAR, tvId); }
export function mkFunc(paramTy: i32, retTy: i32): i32 { return allocType(TY_FUNC, paramTy, retTy); }
export function mkForAll(tvId: i32, boundTy: i32, bodyTy: i32): i32 { return allocType(TY_FORALL, tvId, boundTy, bodyTy); }
export function mkRefined(baseTy: i32, predKind: i32, loVal: i32 = 0, hiVal: i32 = 0): i32 {
  return allocType(TY_REFINED, baseTy, predKind, loVal, hiVal);
}

export function mkRecordFromPtr(namesPtr: usize, tysPtr: usize, count: i32, depSelfVar: i32 = -1): i32 {
  const start = numFields;
  for (let i: i32 = 0; i < count; i++) {
    pushField(load<i32>(namesPtr + <usize>(i * 4)), load<i32>(tysPtr + <usize>(i * 4)));
  }
  return allocType(TY_RECORD, start, count, depSelfVar);
}

export function typeEquals(a: i32, b: i32): bool {
  if (a == b) return true;
  if (a < 0 || b < 0) return false;
  const ka = tyKind(a);
  const kb = tyKind(b);
  if (ka != kb) return false;
  switch (ka) {
    case TY_TOP:
    case TY_BOT:
    case TY_INT:
    case TY_BOOL:
    case TY_STR:
    case TY_UNIT:
      return true;
    case TY_VAR:
      return tyA(a) == tyA(b);
    case TY_FUNC:
      return typeEquals(tyA(a), tyA(b)) && typeEquals(tyB(a), tyB(b));
    case TY_REFINED:
      return tyB(a) == tyB(b) && tyC(a) == tyC(b) && tyD(a) == tyD(b) && typeEquals(tyA(a), tyA(b));
    case TY_RECORD: {
      const ca = tyB(a);
      const cb = tyB(b);
      if (ca != cb) return false;
      const sa = tyA(a);
      const sb = tyA(b);
      for (let i: i32 = 0; i < ca; i++) {
        if (fieldName(sa + i) != fieldName(sb + i)) return false;
        if (!typeEquals(fieldTy(sa + i), fieldTy(sb + i))) return false;
      }
      return true;
    }
    case TY_UNION:
    case TY_INTER: {
      const ca = tyB(a);
      const cb = tyB(b);
      if (ca != cb) return false;
      const sa = tyA(a);
      const sb = tyA(b);
      for (let i: i32 = 0; i < ca; i++) {
        if (!typeEquals(memberTy(sa + i), memberTy(sb + i))) return false;
      }
      return true;
    }
    case TY_FORALL: {
      if (!typeEquals(tyB(a), tyB(b))) return false;
      if (tyA(a) == tyA(b)) return typeEquals(tyC(a), tyC(b));
      const tv = freshTv();
      const bodyA = substType(tyC(a), tyA(a), mkVar(tv));
      const bodyB = substType(tyC(b), tyA(b), mkVar(tv));
      return typeEquals(bodyA, bodyB);
    }
    default:
      return false;
  }
}

// Capture-avoiding substitution ty[tvId := replTy]
export function substType(ty: i32, tvId: i32, replTy: i32): i32 {
  const k = tyKind(ty);
  switch (k) {
    case TY_TOP:
    case TY_BOT:
    case TY_INT:
    case TY_BOOL:
    case TY_STR:
    case TY_UNIT:
      return ty;
    case TY_VAR:
      return tyA(ty) == tvId ? replTy : ty;
    case TY_FUNC: {
      const na = substType(tyA(ty), tvId, replTy);
      const nb = substType(tyB(ty), tvId, replTy);
      if (na == tyA(ty) && nb == tyB(ty)) return ty;
      return mkFunc(na, nb);
    }
    case TY_REFINED: {
      const nb = substType(tyA(ty), tvId, replTy);
      if (nb == tyA(ty)) return ty;
      return mkRefined(nb, tyB(ty), tyC(ty), tyD(ty));
    }
    case TY_RECORD: {
      const start = tyA(ty);
      const count = tyB(ty);
      const newStart = numFields;
      for (let i: i32 = 0; i < count; i++) {
        pushField(fieldName(start + i), substType(fieldTy(start + i), tvId, replTy));
      }
      return allocType(TY_RECORD, newStart, count, tyC(ty));
    }
    case TY_UNION:
    case TY_INTER: {
      const start = tyA(ty);
      const count = tyB(ty);
      const newStart = numMembers;
      for (let i: i32 = 0; i < count; i++) {
        pushMember(substType(memberTy(start + i), tvId, replTy));
      }
      return allocType(k, newStart, count);
    }
    case TY_FORALL: {
      const boundTv = tyA(ty);
      const newBound = substType(tyB(ty), tvId, replTy);
      if (boundTv == tvId) {
        return mkForAll(boundTv, newBound, tyC(ty));
      }
      // Alpha-rename boundTv to avoid capture
      const fv = freshTv();
      const renamedBody = substType(tyC(ty), boundTv, mkVar(fv));
      const newBody = substType(renamedBody, tvId, replTy);
      return mkForAll(fv, newBound, newBody);
    }
    default:
      return ty;
  }
}

const BUF_UNION_TMP: usize = memory.data(32 * 4);

export function mkUnion(a: i32, b: i32): i32 {
  if (tyKind(a) == TY_BOT) return b;
  if (tyKind(b) == TY_BOT) return a;
  if (tyKind(a) == TY_TOP || tyKind(b) == TY_TOP) return mkTop();
  if (typeEquals(a, b)) return a;

  let cnt: i32 = 0;

  if (tyKind(a) == TY_UNION) {
    const sa = tyA(a); const na = tyB(a);
    for (let i: i32 = 0; i < na; i++) {
      const m = memberTy(sa + i);
      let dup = false;
      for (let j: i32 = 0; j < cnt; j++) if (typeEquals(load<i32>(BUF_UNION_TMP + <usize>(j * 4)), m)) { dup = true; break; }
      if (!dup && cnt < 32) store<i32>(BUF_UNION_TMP + <usize>((cnt++) * 4), m);
    }
  } else {
    store<i32>(BUF_UNION_TMP + <usize>((cnt++) * 4), a);
  }

  if (tyKind(b) == TY_UNION) {
    const sb = tyA(b); const nb = tyB(b);
    for (let i: i32 = 0; i < nb; i++) {
      const m = memberTy(sb + i);
      let dup = false;
      for (let j: i32 = 0; j < cnt; j++) if (typeEquals(load<i32>(BUF_UNION_TMP + <usize>(j * 4)), m)) { dup = true; break; }
      if (!dup && cnt < 32) store<i32>(BUF_UNION_TMP + <usize>((cnt++) * 4), m);
    }
  } else {
    let dup = false;
    for (let j: i32 = 0; j < cnt; j++) if (typeEquals(load<i32>(BUF_UNION_TMP + <usize>(j * 4)), b)) { dup = true; break; }
    if (!dup && cnt < 32) store<i32>(BUF_UNION_TMP + <usize>((cnt++) * 4), b);
  }

  if (cnt == 1) return load<i32>(BUF_UNION_TMP);
  const start = numMembers;
  for (let i: i32 = 0; i < cnt; i++) pushMember(load<i32>(BUF_UNION_TMP + <usize>(i * 4)));
  return allocType(TY_UNION, start, cnt);
}

export function mkInter(a: i32, b: i32): i32 {
  if (tyKind(a) == TY_TOP) return b;
  if (tyKind(b) == TY_TOP) return a;
  if (tyKind(a) == TY_BOT || tyKind(b) == TY_BOT) return mkBot();
  if (typeEquals(a, b)) return a;

  const start = numMembers;
  pushMember(a);
  pushMember(b);
  return allocType(TY_INTER, start, 2);
}

export function hashType(id: i32): u64 {
  if (id < 0) return 0xdead;
  let h: u64 = 14695981039346656037 ^ <u64>tyKind(id);
  h *= 1099511628211;
  const k = tyKind(id);
  switch (k) {
    case TY_VAR:
      return (h ^ <u64>tyA(id)) * 1099511628211;
    case TY_FUNC:
      return ((h ^ hashType(tyA(id))) * 1099511628211 ^ hashType(tyB(id))) * 1099511628211;
    case TY_REFINED:
      return ((h ^ hashType(tyA(id))) * 1099511628211 ^ <u64>((tyB(id) << 16) ^ tyC(id) ^ tyD(id))) * 1099511628211;
    case TY_RECORD: {
      const s = tyA(id); const c = tyB(id);
      for (let i: i32 = 0; i < c; i++) {
        h = (h ^ <u64>fieldName(s + i)) * 1099511628211;
        h = (h ^ hashType(fieldTy(s + i))) * 1099511628211;
      }
      return h;
    }
    case TY_UNION:
    case TY_INTER: {
      const s = tyA(id); const c = tyB(id);
      for (let i: i32 = 0; i < c; i++) {
        h = (h ^ hashType(memberTy(s + i))) * 1099511628211;
      }
      return h;
    }
    case TY_FORALL:
      return ((h ^ hashType(tyB(id))) * 1099511628211 ^ hashType(tyC(id))) * 1099511628211;
    default:
      return h;
  }
}
