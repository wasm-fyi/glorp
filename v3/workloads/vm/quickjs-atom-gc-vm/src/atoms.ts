// QuickJS-inspired Interned Atom Table with FNV-1a open-addressing hash buckets.
// Every identifier, property key, and string literal is interned to a unique i32 JSAtom.

const MAX_ATOMS: i32 = 512;
const HASH_SIZE: i32 = 1024; // power of 2
const STR_BUF_SIZE: i32 = 16384;

const atomOff: usize = memory.data(MAX_ATOMS * 4);
const atomLen: usize = memory.data(MAX_ATOMS * 2);
const atomHash: usize = memory.data(MAX_ATOMS * 4);
const hashBucket: usize = memory.data(HASH_SIZE * 4);
const strPool: usize = memory.data(STR_BUF_SIZE);

export let atomCount: i32 = 0;
let strCursor: i32 = 0;
export let atomLookups: i32 = 0;
export let atomHits: i32 = 0;

// Built-in well-known atoms (matching QuickJS js_atom pattern)
export let ATOM_LENGTH: i32 = 0;
export let ATOM_PUSH: i32 = 0;
export let ATOM_POP: i32 = 0;
export let ATOM_META: i32 = 0;
export let ATOM_PROTO: i32 = 0;
export let ATOM_MESSAGE: i32 = 0;

export function hashBytes(ptr: usize, len: i32): u32 {
  let h: u32 = 2166136261;
  for (let i = 0; i < len; i++) {
    h ^= <u32>load<u8>(ptr + <usize>i);
    h *= 16777619;
  }
  return h == 0 ? 1 : h;
}

export function resetAtoms(): void {
  atomCount = 0;
  strCursor = 0;
  atomLookups = 0;
  atomHits = 0;
  memory.fill(hashBucket, 0xFF, <usize>(HASH_SIZE * 4)); // -1 empty

  // Reserve slot 0 as empty sentinel
  store<i32>(atomOff, 0);
  store<u16>(atomLen, 0);
  store<u32>(atomHash, 0);
  atomCount = 1;

  ATOM_LENGTH = internAscii("length");
  ATOM_PUSH = internAscii("push");
  ATOM_POP = internAscii("pop");
  ATOM_META = internAscii("__shapeMeta");
  ATOM_PROTO = internAscii("__proto__");
  ATOM_MESSAGE = internAscii("message");
}

function eqAtomStr(id: i32, ptr: usize, len: i32): bool {
  const alen = <i32>load<u16>(atomLen + <usize>(id << 1));
  if (alen != len) return false;
  const aoff = load<i32>(atomOff + <usize>(id << 2));
  for (let i = 0; i < len; i++) {
    if (load<u8>(strPool + <usize>(aoff + i)) != load<u8>(ptr + <usize>i)) {
      return false;
    }
  }
  return true;
}

export function internSlice(ptr: usize, len: i32): i32 {
  atomLookups++;
  const h = hashBytes(ptr, len);
  const mask = HASH_SIZE - 1;
  let slot = <i32>(h & <u32>mask);
  for (let probe = 0; probe < HASH_SIZE; probe++) {
    const id = load<i32>(hashBucket + <usize>(slot << 2));
    if (id < 0) {
      if (atomCount >= MAX_ATOMS || strCursor + len + 1 >= STR_BUF_SIZE) return 0;
      const newId = atomCount++;
      const off = strCursor;
      memory.copy(strPool + <usize>off, ptr, <usize>len);
      store<u8>(strPool + <usize>(off + len), 0);
      strCursor += len + 1;
      store<i32>(atomOff + <usize>(newId << 2), off);
      store<u16>(atomLen + <usize>(newId << 1), <u16>len);
      store<u32>(atomHash + <usize>(newId << 2), h);
      store<i32>(hashBucket + <usize>(slot << 2), newId);
      return newId;
    }
    if (load<u32>(atomHash + <usize>(id << 2)) == h && eqAtomStr(id, ptr, len)) {
      atomHits++;
      return id;
    }
    slot = (slot + 1) & mask;
  }
  return 0;
}

const asciiScratch: usize = memory.data(256);

export function internAscii(s: string): i32 {
  const n = min<i32>(s.length, 255);
  for (let i = 0; i < n; i++) {
    store<u8>(asciiScratch + <usize>i, <u8>s.charCodeAt(i));
  }
  return internSlice(asciiScratch, n);
}

export function getAtomHash(id: i32): u32 {
  if (id <= 0 || id >= atomCount) return 0;
  return load<u32>(atomHash + <usize>(id << 2));
}
