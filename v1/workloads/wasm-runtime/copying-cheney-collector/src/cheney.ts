export const SEMI_SIZE: usize = 64 * 1024;
export const MAX_ROOTS: usize = 256;

const SPACE_A: usize = memory.data(<i32>SEMI_SIZE);
const SPACE_B: usize = memory.data(<i32>SEMI_SIZE);
const ROOTS_BUF: usize = memory.data(<i32>(MAX_ROOTS * 4));

export let fromBase: usize = SPACE_A;
export let toBase: usize = SPACE_B;
export let allocPtr: usize = SPACE_A;
export let freePtr: usize = SPACE_B;
export let rootTop: usize = 0;

export let statCollections: u32 = 0;
export let statAllocObjs: u32 = 0;
export let statEvacuatedObjs: u32 = 0;
export let statEvacuatedBytes: u32 = 0;
export let statForwardHits: u32 = 0;

@inline
function align8(n: usize): usize {
  return (n + 7) & ~<usize>7;
}

@inline
export function encodeHeader(tag: u32, numPtrs: u32, numScalars: u32): u32 {
  return ((numPtrs & 0xFF) << 24) | ((numScalars & 0xFF) << 16) | ((tag & 0x7FFF) << 1);
}

@inline
export function objNumPtrs(hdr: u32): u32 {
  return (hdr >>> 24) & 0xFF;
}

@inline
export function objNumScalars(hdr: u32): u32 {
  return (hdr >>> 16) & 0xFF;
}

@inline
export function objTag(hdr: u32): u32 {
  return (hdr >>> 1) & 0x7FFF;
}

@inline
export function objByteSize(hdr: u32): usize {
  const words = <usize>(objNumPtrs(hdr) + objNumScalars(hdr));
  return align8(8 + words * 4);
}

export function resetCollector(): void {
  fromBase = SPACE_A;
  toBase = SPACE_B;
  allocPtr = SPACE_A;
  freePtr = SPACE_B;
  rootTop = 0;
  statCollections = 0;
  statAllocObjs = 0;
  statEvacuatedObjs = 0;
  statEvacuatedBytes = 0;
  statForwardHits = 0;
}

@inline
export function pushRoot(obj: usize): usize {
  const idx = rootTop;
  if (idx >= MAX_ROOTS) return idx;
  store<u32>(ROOTS_BUF + idx * 4, <u32>obj);
  rootTop = idx + 1;
  return idx;
}

@inline
export function setRoot(idx: usize, obj: usize): void {
  if (idx < rootTop) {
    store<u32>(ROOTS_BUF + idx * 4, <u32>obj);
  }
}

@inline
export function getRoot(idx: usize): usize {
  return <usize>load<u32>(ROOTS_BUF + idx * 4);
}

@inline
export function popRoots(newTop: usize): void {
  if (newTop <= rootTop) {
    rootTop = newTop;
  }
}

@inline
export function getPtrField(obj: usize, idx: u32): usize {
  return <usize>load<u32>(obj + 8 + (<usize>idx) * 4);
}

@inline
export function setPtrField(obj: usize, idx: u32, child: usize): void {
  store<u32>(obj + 8 + (<usize>idx) * 4, <u32>child);
}

@inline
export function getScalarField(obj: usize, idx: u32): u32 {
  const hdr = load<u32>(obj);
  const nPtrs = objNumPtrs(hdr);
  return load<u32>(obj + 8 + (<usize>(nPtrs + idx)) * 4);
}

@inline
export function setScalarField(obj: usize, idx: u32, val: u32): void {
  const hdr = load<u32>(obj);
  const nPtrs = objNumPtrs(hdr);
  store<u32>(obj + 8 + (<usize>(nPtrs + idx)) * 4, val);
}

@inline
export function getObjMeta(obj: usize): u32 {
  return load<u32>(obj + 4);
}

@inline
export function inFromSpace(addr: usize): bool {
  return addr >= fromBase && addr < fromBase + SEMI_SIZE;
}

@inline
export function inToSpace(addr: usize): bool {
  return addr >= toBase && addr < toBase + SEMI_SIZE;
}

function evacuate(ptr: usize): usize {
  if (ptr == 0) return 0;
  const hdr = load<u32>(ptr);
  if ((hdr & 1) != 0) {
    statForwardHits += 1;
    return <usize>(hdr & ~<u32>1);
  }
  const sz = objByteSize(hdr);
  const dst = freePtr;
  // Word-by-word copy (MVP safe, no bulk-memory)
  for (let off: usize = 0; off < sz; off += 4) {
    store<u32>(dst + off, load<u32>(ptr + off));
  }
  // Install forwarding pointer in old from-space header (bit 0 = 1)
  store<u32>(ptr, <u32>dst | 1);
  freePtr = dst + sz;
  statEvacuatedObjs += 1;
  statEvacuatedBytes += <u32>sz;
  return dst;
}

export function collect(): void {
  freePtr = toBase;
  let scanPtr: usize = toBase;

  // 1. Evacuate all root references
  for (let i: usize = 0; i < rootTop; i++) {
    const r = <usize>load<u32>(ROOTS_BUF + i * 4);
    if (r != 0) {
      store<u32>(ROOTS_BUF + i * 4, <u32>evacuate(r));
    }
  }

  // 2. Cheney BFS scan across newly evacuated objects in to-space
  while (scanPtr < freePtr) {
    const hdr = load<u32>(scanPtr);
    const nPtrs = objNumPtrs(hdr);
    for (let i: u32 = 0; i < nPtrs; i++) {
      const fieldAddr = scanPtr + 8 + (<usize>i) * 4;
      const child = <usize>load<u32>(fieldAddr);
      if (child != 0) {
        store<u32>(fieldAddr, <u32>evacuate(child));
      }
    }
    scanPtr += objByteSize(hdr);
  }

  // 3. Flip semi-spaces
  const oldFrom = fromBase;
  fromBase = toBase;
  toBase = oldFrom;
  allocPtr = freePtr;
  statCollections += 1;
}

export function allocObj(tag: u32, numPtrs: u32, numScalars: u32, meta: u32): usize {
  const hdr = encodeHeader(tag, numPtrs, numScalars);
  const sz = objByteSize(hdr);
  if (allocPtr + sz > fromBase + SEMI_SIZE) {
    collect();
    if (allocPtr + sz > fromBase + SEMI_SIZE) {
      return 0;
    }
  }
  const obj = allocPtr;
  allocPtr += sz;
  store<u32>(obj, hdr);
  store<u32>(obj + 4, meta);
  // Zero-initialize pointer & scalar fields
  for (let off: usize = 8; off < sz; off += 4) {
    store<u32>(obj + off, 0);
  }
  statAllocObjs += 1;
  return obj;
}
