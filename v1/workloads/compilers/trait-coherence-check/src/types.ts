// Static arena layout for Type AST nodes, Traits, and Impls (zero runtime allocations)

export const TY_NONE: i32 = -1;
export const TY_CONCRETE: i32 = 1;
export const TY_VAR: i32 = 2;
export const TY_FUNDAMENTAL: i32 = 3;
export const TY_GENERIC: i32 = 4;
export const TY_TUPLE: i32 = 5;

export const MAX_TERMS: i32 = 2048;
export const TERM_STRIDE: i32 = 20; // 5 x i32: kind, a(crate/var/wrapper), b(id/inner/arg0), c(arg1/unused), d(extra)
const TERMS_BUF: usize = memory.data(MAX_TERMS * TERM_STRIDE);

export const MAX_TRAITS: i32 = 64;
export const TRAIT_STRIDE: i32 = 8; // 2 x i32: crateId, hasArg
const TRAITS_BUF: usize = memory.data(MAX_TRAITS * TRAIT_STRIDE);

export const MAX_IMPLS: i32 = 256;
export const IMPL_STRIDE: i32 = 24; // 6 x i32: crateId, traitId, selfTerm, argTerm, isNegative, markerTraitId
const IMPLS_BUF: usize = memory.data(MAX_IMPLS * IMPL_STRIDE);

export let numTerms: i32 = 0;
export let numTraits: i32 = 0;
export let numImpls: i32 = 0;

export function resetArena(): void {
  numTerms = 0;
  numTraits = 0;
  numImpls = 0;
}

@inline
export function termKind(id: i32): i32 {
  return load<i32>(TERMS_BUF + (<usize>id) * TERM_STRIDE);
}

@inline
export function termA(id: i32): i32 {
  return load<i32>(TERMS_BUF + (<usize>id) * TERM_STRIDE + 4);
}

@inline
export function termB(id: i32): i32 {
  return load<i32>(TERMS_BUF + (<usize>id) * TERM_STRIDE + 8);
}

@inline
export function termC(id: i32): i32 {
  return load<i32>(TERMS_BUF + (<usize>id) * TERM_STRIDE + 12);
}

@inline
export function termD(id: i32): i32 {
  return load<i32>(TERMS_BUF + (<usize>id) * TERM_STRIDE + 16);
}

export function mkTerm(kind: i32, a: i32, b: i32, c: i32, d: i32): i32 {
  if (numTerms >= MAX_TERMS) return -1;
  const id = numTerms++;
  const off = TERMS_BUF + (<usize>id) * TERM_STRIDE;
  store<i32>(off, kind);
  store<i32>(off + 4, a);
  store<i32>(off + 8, b);
  store<i32>(off + 12, c);
  store<i32>(off + 16, d);
  return id;
}

@inline
export function mkConcrete(crateId: i32, typeId: i32): i32 {
  return mkTerm(TY_CONCRETE, crateId, typeId, TY_NONE, TY_NONE);
}

@inline
export function mkVar(varId: i32): i32 {
  return mkTerm(TY_VAR, varId, TY_NONE, TY_NONE, TY_NONE);
}

@inline
export function mkFundamental(wrapperId: i32, inner: i32): i32 {
  return mkTerm(TY_FUNDAMENTAL, wrapperId, inner, TY_NONE, TY_NONE);
}

@inline
export function mkGeneric(crateId: i32, ctorId: i32, arg0: i32, arg1: i32): i32 {
  return mkTerm(TY_GENERIC, crateId, ctorId, arg0, arg1);
}

@inline
export function mkTuple(elem0: i32, elem1: i32): i32 {
  return mkTerm(TY_TUPLE, elem0, elem1, TY_NONE, TY_NONE);
}

export function addTrait(crateId: i32, hasArg: i32): i32 {
  if (numTraits >= MAX_TRAITS) return -1;
  const id = numTraits++;
  const off = TRAITS_BUF + (<usize>id) * TRAIT_STRIDE;
  store<i32>(off, crateId);
  store<i32>(off + 4, hasArg);
  return id;
}

@inline
export function traitCrate(id: i32): i32 {
  return load<i32>(TRAITS_BUF + (<usize>id) * TRAIT_STRIDE);
}

@inline
export function traitHasArg(id: i32): i32 {
  return load<i32>(TRAITS_BUF + (<usize>id) * TRAIT_STRIDE + 4);
}

export function addImpl(crateId: i32, traitId: i32, selfTerm: i32, argTerm: i32, isNeg: i32, markerReq: i32): i32 {
  if (numImpls >= MAX_IMPLS) return -1;
  const id = numImpls++;
  const off = IMPLS_BUF + (<usize>id) * IMPL_STRIDE;
  store<i32>(off, crateId);
  store<i32>(off + 4, traitId);
  store<i32>(off + 8, selfTerm);
  store<i32>(off + 12, argTerm);
  store<i32>(off + 16, isNeg);
  store<i32>(off + 20, markerReq);
  return id;
}

@inline
export function implCrate(id: i32): i32 {
  return load<i32>(IMPLS_BUF + (<usize>id) * IMPL_STRIDE);
}

@inline
export function implTrait(id: i32): i32 {
  return load<i32>(IMPLS_BUF + (<usize>id) * IMPL_STRIDE + 4);
}

@inline
export function implSelf(id: i32): i32 {
  return load<i32>(IMPLS_BUF + (<usize>id) * IMPL_STRIDE + 8);
}

@inline
export function implArg(id: i32): i32 {
  return load<i32>(IMPLS_BUF + (<usize>id) * IMPL_STRIDE + 12);
}

@inline
export function implIsNeg(id: i32): i32 {
  return load<i32>(IMPLS_BUF + (<usize>id) * IMPL_STRIDE + 16);
}

@inline
export function implMarkerReq(id: i32): i32 {
  return load<i32>(IMPLS_BUF + (<usize>id) * IMPL_STRIDE + 20);
}
