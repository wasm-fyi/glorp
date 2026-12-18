// Flat static memory pools for zero-import, zero-GC AssemblyScript (--runtime stub)

export const MAX_TYPES: i32 = 2048;
export const MAX_FIELDS: i32 = 4096;   // (nameId: i32, tyId: i32)
export const MAX_MEMBERS: i32 = 4096;  // tyId elements for Union / Inter
export const MAX_EXPRS: i32 = 2048;
export const MAX_ENV: i32 = 512;
export const MAX_TV_BOUNDS: i32 = 128;
export const MAX_SUB_MEMO: i32 = 512;
export const MAX_BLAME: i32 = 128;

// Type struct layout: 8 * i32 = 32 bytes per Type
// [0]=kind, [1]=a, [2]=b, [3]=c, [4]=d
const TYPE_STRIDE: usize = 32;
const BUF_TYPES: usize = memory.data(MAX_TYPES * 32);
const BUF_FIELDS: usize = memory.data(MAX_FIELDS * 8);   // nameId:i32, tyId:i32
const BUF_MEMBERS: usize = memory.data(MAX_MEMBERS * 4); // tyId:i32

// Expr struct layout: 8 * i32 = 32 bytes per Expr
// [0]=kind, [1]=spanId, [2]=a, [3]=b, [4]=c, [5]=d, [6]=imm
const EXPR_STRIDE: usize = 32;
const BUF_EXPRS: usize = memory.data(MAX_EXPRS * 32);
const BUF_EFIELDS: usize = memory.data(MAX_FIELDS * 8);  // nameId:i32, exprId:i32

// Var binding env: (varId: i32, tyId: i32) = 8 bytes
const BUF_ENV: usize = memory.data(MAX_ENV * 8);
// TV bound env: (tvId: i32, boundTyId: i32) = 8 bytes
const BUF_TV_ENV: usize = memory.data(MAX_TV_BOUNDS * 8);
// Subtype visited/memo pairs: (subTy: i32, supTy: i32, res: i32) = 12 bytes
const BUF_SUB_MEMO: usize = memory.data(MAX_SUB_MEMO * 12);
// Blame stack frames: (spanId: i32, expectedTy: i32, actualTy: i32, reason: i32) = 16 bytes
const BUF_BLAME: usize = memory.data(MAX_BLAME * 16);

export let numTypes: i32 = 0;
export let numFields: i32 = 0;
export let numMembers: i32 = 0;
export let numExprs: i32 = 0;
export let numEFields: i32 = 0;
export let envLen: i32 = 0;
export let tvEnvLen: i32 = 0;
export let subMemoLen: i32 = 0;
export let blameDepth: i32 = 0;

// Latched deepest diagnostic on first failure
export let diagSpan: i32 = -1;
export let diagExpected: i32 = -1;
export let diagActual: i32 = -1;
export let diagReason: i32 = 0;
export let diagStackHash: u64 = 0;

export function resetAllPools(): void {
  numTypes = 0;
  numFields = 0;
  numMembers = 0;
  numExprs = 0;
  numEFields = 0;
  envLen = 0;
  tvEnvLen = 0;
  subMemoLen = 0;
  blameDepth = 0;
  clearDiag();
}

export function clearDiag(): void {
  diagSpan = -1;
  diagExpected = -1;
  diagActual = -1;
  diagReason = 0;
  diagStackHash = 0;
}

@inline
export function allocType(kind: i32, a: i32 = 0, b: i32 = 0, c: i32 = 0, d: i32 = 0): i32 {
  const id = numTypes++;
  const ptr = BUF_TYPES + (<usize>id * TYPE_STRIDE);
  store<i32>(ptr, kind);
  store<i32>(ptr + 4, a);
  store<i32>(ptr + 8, b);
  store<i32>(ptr + 12, c);
  store<i32>(ptr + 16, d);
  return id;
}

@inline export function tyKind(id: i32): i32 { return load<i32>(BUF_TYPES + (<usize>id * TYPE_STRIDE)); }
@inline export function tyA(id: i32): i32 { return load<i32>(BUF_TYPES + (<usize>id * TYPE_STRIDE) + 4); }
@inline export function tyB(id: i32): i32 { return load<i32>(BUF_TYPES + (<usize>id * TYPE_STRIDE) + 8); }
@inline export function tyC(id: i32): i32 { return load<i32>(BUF_TYPES + (<usize>id * TYPE_STRIDE) + 12); }
@inline export function tyD(id: i32): i32 { return load<i32>(BUF_TYPES + (<usize>id * TYPE_STRIDE) + 16); }

@inline
export function pushField(nameId: i32, tyId: i32): i32 {
  const idx = numFields++;
  const ptr = BUF_FIELDS + (<usize>idx * 8);
  store<i32>(ptr, nameId);
  store<i32>(ptr + 4, tyId);
  return idx;
}

@inline export function fieldName(idx: i32): i32 { return load<i32>(BUF_FIELDS + (<usize>idx * 8)); }
@inline export function fieldTy(idx: i32): i32 { return load<i32>(BUF_FIELDS + (<usize>idx * 8) + 4); }

@inline
export function pushMember(tyId: i32): i32 {
  const idx = numMembers++;
  store<i32>(BUF_MEMBERS + (<usize>idx * 4), tyId);
  return idx;
}

@inline export function memberTy(idx: i32): i32 { return load<i32>(BUF_MEMBERS + (<usize>idx * 4)); }

@inline
export function allocExpr(kind: i32, spanId: i32, a: i32 = 0, b: i32 = 0, c: i32 = 0, d: i32 = 0, imm: i32 = 0): i32 {
  const id = numExprs++;
  const ptr = BUF_EXPRS + (<usize>id * EXPR_STRIDE);
  store<i32>(ptr, kind);
  store<i32>(ptr + 4, spanId);
  store<i32>(ptr + 8, a);
  store<i32>(ptr + 12, b);
  store<i32>(ptr + 16, c);
  store<i32>(ptr + 20, d);
  store<i32>(ptr + 24, imm);
  return id;
}

@inline export function exKind(id: i32): i32 { return load<i32>(BUF_EXPRS + (<usize>id * EXPR_STRIDE)); }
@inline export function exSpan(id: i32): i32 { return load<i32>(BUF_EXPRS + (<usize>id * EXPR_STRIDE) + 4); }
@inline export function exA(id: i32): i32 { return load<i32>(BUF_EXPRS + (<usize>id * EXPR_STRIDE) + 8); }
@inline export function exB(id: i32): i32 { return load<i32>(BUF_EXPRS + (<usize>id * EXPR_STRIDE) + 12); }
@inline export function exC(id: i32): i32 { return load<i32>(BUF_EXPRS + (<usize>id * EXPR_STRIDE) + 16); }
@inline export function exD(id: i32): i32 { return load<i32>(BUF_EXPRS + (<usize>id * EXPR_STRIDE) + 20); }
@inline export function exImm(id: i32): i32 { return load<i32>(BUF_EXPRS + (<usize>id * EXPR_STRIDE) + 24); }

@inline
export function pushEField(nameId: i32, exprId: i32): i32 {
  const idx = numEFields++;
  const ptr = BUF_EFIELDS + (<usize>idx * 8);
  store<i32>(ptr, nameId);
  store<i32>(ptr + 4, exprId);
  return idx;
}

@inline export function efieldName(idx: i32): i32 { return load<i32>(BUF_EFIELDS + (<usize>idx * 8)); }
@inline export function efieldExpr(idx: i32): i32 { return load<i32>(BUF_EFIELDS + (<usize>idx * 8) + 4); }

export function pushVar(varId: i32, tyId: i32): i32 {
  const prevLen = envLen;
  const ptr = BUF_ENV + (<usize>envLen * 8);
  store<i32>(ptr, varId);
  store<i32>(ptr + 4, tyId);
  envLen += 1;
  return prevLen;
}

export function popEnvTo(prevLen: i32): void {
  envLen = prevLen;
}

export function lookupVar(varId: i32): i32 {
  for (let i = envLen - 1; i >= 0; i--) {
    const ptr = BUF_ENV + (<usize>i * 8);
    if (load<i32>(ptr) == varId) return load<i32>(ptr + 4);
  }
  return -1;
}

export function pushTvBound(tvId: i32, boundTyId: i32): i32 {
  const prevLen = tvEnvLen;
  const ptr = BUF_TV_ENV + (<usize>tvEnvLen * 8);
  store<i32>(ptr, tvId);
  store<i32>(ptr + 4, boundTyId);
  tvEnvLen += 1;
  return prevLen;
}

export function popTvEnvTo(prevLen: i32): void {
  tvEnvLen = prevLen;
}

export function lookupTvBound(tvId: i32): i32 {
  for (let i = tvEnvLen - 1; i >= 0; i--) {
    const ptr = BUF_TV_ENV + (<usize>i * 8);
    if (load<i32>(ptr) == tvId) return load<i32>(ptr + 4);
  }
  return -1;
}

export function resetSubMemo(): void {
  subMemoLen = 0;
}

export function lookupSubMemo(subTy: i32, supTy: i32): i32 {
  for (let i = subMemoLen - 1; i >= 0; i--) {
    const ptr = BUF_SUB_MEMO + (<usize>i * 12);
    if (load<i32>(ptr) == subTy && load<i32>(ptr + 4) == supTy) {
      return load<i32>(ptr + 8); // 1=true, 0=false, 2=active(coinductive assumption)
    }
  }
  return -1;
}

export function pushSubMemo(subTy: i32, supTy: i32, res: i32): i32 {
  const idx = subMemoLen;
  if (idx < MAX_SUB_MEMO) {
    const ptr = BUF_SUB_MEMO + (<usize>idx * 12);
    store<i32>(ptr, subTy);
    store<i32>(ptr + 4, supTy);
    store<i32>(ptr + 8, res);
    subMemoLen += 1;
  }
  return idx;
}

export function setSubMemo(idx: i32, res: i32): void {
  if (idx >= 0 && idx < subMemoLen) {
    store<i32>(BUF_SUB_MEMO + (<usize>idx * 12) + 8, res);
  }
}

export function pushBlame(spanId: i32, expectedTy: i32, actualTy: i32, reason: i32): void {
  if (blameDepth < MAX_BLAME) {
    const ptr = BUF_BLAME + (<usize>blameDepth * 16);
    store<i32>(ptr, spanId);
    store<i32>(ptr + 4, expectedTy);
    store<i32>(ptr + 8, actualTy);
    store<i32>(ptr + 12, reason);
    blameDepth += 1;
  }
}

export function popBlame(): void {
  if (blameDepth > 0) blameDepth -= 1;
}

export function recordFailure(spanId: i32, expectedTy: i32, actualTy: i32, reason: i32): void {
  if (diagSpan != -1) return; // keep first/deepest localized blame
  diagSpan = spanId;
  diagExpected = expectedTy;
  diagActual = actualTy;
  diagReason = reason;
  let h: u64 = 14695981039346656037;
  for (let i: i32 = 0; i < blameDepth; i++) {
    const ptr = BUF_BLAME + (<usize>i * 16);
    h = (h ^ <u64>load<i32>(ptr)) * 1099511628211;
    h = (h ^ <u64>load<i32>(ptr + 12)) * 1099511628211;
  }
  diagStackHash = h;
}
