// Flatt's Sets-of-Scopes Hygiene Representation (up to 256 lexical/macro scopes)
export const SCOPE_WORDS: i32 = 4;
export const MAX_SCOPESETS: i32 = 4096;
export const MAX_BINDINGS: i32 = 2048;

const SCOPE_MEM: usize = memory.data(MAX_SCOPESETS * SCOPE_WORDS * 8);
// Bindings: symId (i32), scopeSetId (i32), bindingId (i32), kind (i32), payload (i32) => 20 bytes
const BIND_STRIDE: usize = 20;
const BIND_MEM: usize = memory.data(MAX_BINDINGS * BIND_STRIDE);

let numScopeSets: i32 = 1; // 0 is empty scope set
let nextScopeId: i32 = 1;
let numBindings: i32 = 0;
let nextBindingId: i32 = 1;

export const BIND_LEXICAL: i32 = 1;
export const BIND_MACRO: i32 = 2;
export const BIND_PRIM: i32 = 3;

export function resetScopes(): void {
  numScopeSets = 1;
  nextScopeId = 1;
  numBindings = 0;
  nextBindingId = 1;
  for (let w: i32 = 0; w < SCOPE_WORDS; w++) {
    store<u64>(SCOPE_MEM + <usize>(w * 8), 0);
  }
}

export function freshScope(): i32 {
  const s = nextScopeId;
  if (s < SCOPE_WORDS * 64 - 1) {
    nextScopeId = s + 1;
  }
  return s;
}

export function emptyScopeSet(): i32 {
  return 0;
}

@inline
function scopeWordPtr(setId: i32, w: i32): usize {
  return SCOPE_MEM + <usize>((setId * SCOPE_WORDS + w) * 8);
}

export function scopeSetAdd(setId: i32, scope: i32): i32 {
  const wIdx = scope >>> 6;
  const bit: u64 = <u64>1 << <u64>(scope & 63);
  if ((load<u64>(scopeWordPtr(setId, wIdx)) & bit) != 0) {
    return setId;
  }
  if (numScopeSets >= MAX_SCOPESETS) return setId;
  const nid = numScopeSets++;
  for (let w: i32 = 0; w < SCOPE_WORDS; w++) {
    store<u64>(scopeWordPtr(nid, w), load<u64>(scopeWordPtr(setId, w)));
  }
  const p = scopeWordPtr(nid, wIdx);
  store<u64>(p, load<u64>(p) | bit);
  return nid;
}

export function scopeSetFlip(setId: i32, scope: i32): i32 {
  if (numScopeSets >= MAX_SCOPESETS) return setId;
  const nid = numScopeSets++;
  for (let w: i32 = 0; w < SCOPE_WORDS; w++) {
    store<u64>(scopeWordPtr(nid, w), load<u64>(scopeWordPtr(setId, w)));
  }
  const wIdx = scope >>> 6;
  const bit: u64 = <u64>1 << <u64>(scope & 63);
  const p = scopeWordPtr(nid, wIdx);
  store<u64>(p, load<u64>(p) ^ bit);
  return nid;
}

export function scopeSetIsSubset(a: i32, b: i32): bool {
  for (let w: i32 = 0; w < SCOPE_WORDS; w++) {
    const va = load<u64>(scopeWordPtr(a, w));
    const vb = load<u64>(scopeWordPtr(b, w));
    if ((va & ~vb) != 0) return false;
  }
  return true;
}

export function scopeSetSize(a: i32): i32 {
  let cnt: i32 = 0;
  for (let w: i32 = 0; w < SCOPE_WORDS; w++) {
    let x = load<u64>(scopeWordPtr(a, w));
    while (x != 0) {
      x &= x - 1;
      cnt++;
    }
  }
  return cnt;
}

export function scopeSetHash(a: i32): u64 {
  let h: u64 = 14695981039346656037;
  for (let w: i32 = 0; w < SCOPE_WORDS; w++) {
    h ^= load<u64>(scopeWordPtr(a, w));
    h *= 1099511628211;
  }
  return h;
}

export function addBinding(symId: i32, scopeSetId: i32, kind: i32, payload: i32): i32 {
  if (numBindings >= MAX_BINDINGS) return -1;
  const idx = numBindings++;
  const bid = nextBindingId++;
  const base = BIND_MEM + <usize>(idx * BIND_STRIDE);
  store<i32>(base + 0, symId);
  store<i32>(base + 4, scopeSetId);
  store<i32>(base + 8, bid);
  store<i32>(base + 12, kind);
  store<i32>(base + 16, payload);
  return bid;
}

export function getBindingCount(): i32 {
  return numBindings;
}

export function getBindingKind(idx: i32): i32 {
  return load<i32>(BIND_MEM + <usize>(idx * BIND_STRIDE) + 12);
}

export function getBindingId(idx: i32): i32 {
  return load<i32>(BIND_MEM + <usize>(idx * BIND_STRIDE) + 8);
}

export function getBindingPayload(idx: i32): i32 {
  return load<i32>(BIND_MEM + <usize>(idx * BIND_STRIDE) + 16);
}

export function setBindingPayload(idx: i32, payload: i32): void {
  store<i32>(BIND_MEM + <usize>(idx * BIND_STRIDE) + 16, payload);
}

// Resolve identifier using Flatt's maximal-subset rule; returns binding index or -1 if unbound
export function resolveBindingIndex(symId: i32, scopeSetId: i32): i32 {
  let bestIdx: i32 = -1;
  let bestSize: i32 = -1;
  let ambiguous: bool = false;

  for (let i: i32 = 0; i < numBindings; i++) {
    const base = BIND_MEM + <usize>(i * BIND_STRIDE);
    if (load<i32>(base + 0) != symId) continue;
    const bScopes = load<i32>(base + 4);
    if (scopeSetIsSubset(bScopes, scopeSetId)) {
      const sz = scopeSetSize(bScopes);
      if (sz > bestSize) {
        bestSize = sz;
        bestIdx = i;
        ambiguous = false;
      } else if (sz == bestSize) {
        ambiguous = true;
      }
    }
  }
  if (ambiguous) return -1;
  return bestIdx;
}
