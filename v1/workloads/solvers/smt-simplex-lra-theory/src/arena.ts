// Deterministic linear-memory bump arena for pure Wasm 1.0 MVP
// Zero GC, zero host imports, 100% resettable & idempotent across invocations.

const PAGE_SIZE: usize = 65536;
const ARENA_PAGES: i32 = 256; // 16 MiB deterministic workspace
const ARENA_BYTES: usize = (<usize>ARENA_PAGES) * PAGE_SIZE;

let arenaBase: usize = 0;
let arenaPos: usize = 0;
let arenaEnd: usize = 0;

export function arenaReset(): void {
  if (arenaBase == 0) {
    const oldPages = memory.size();
    const res = memory.grow(ARENA_PAGES);
    if (res < 0) unreachable();
    arenaBase = (<usize>oldPages) * PAGE_SIZE;
    arenaEnd = arenaBase + ARENA_BYTES;
  }
  arenaPos = arenaBase;
}

@inline
export function arenaMark(): usize {
  return arenaPos;
}

@inline
export function arenaRewind(mark: usize): void {
  arenaPos = mark;
}

@inline
function align8(p: usize): usize {
  return (p + 7) & ~(<usize>7);
}

export function arenaAllocBytes(bytes: usize): usize {
  const ptr = align8(arenaPos);
  const next = ptr + bytes;
  if (next > arenaEnd) unreachable();
  arenaPos = next;
  return ptr;
}

@inline
export function arenaAllocI32(count: i32): usize {
  return arenaAllocBytes((<usize>count) << 2);
}

@inline
export function arenaAllocU32(count: i32): usize {
  return arenaAllocBytes((<usize>count) << 2);
}

@inline
export function arenaAllocI64(count: i32): usize {
  return arenaAllocBytes((<usize>count) << 3);
}

@inline
export function arenaAllocPtrs(count: i32): usize {
  return arenaAllocBytes((<usize>count) << 2);
}

export function zeroI32(ptr: usize, count: i32): void {
  for (let i = 0; i < count; i++) {
    store<i32>(ptr + ((<usize>i) << 2), 0);
  }
}

export function fillI32(ptr: usize, count: i32, val: i32): void {
  for (let i = 0; i < count; i++) {
    store<i32>(ptr + ((<usize>i) << 2), val);
  }
}

export function zeroU32(ptr: usize, count: i32): void {
  for (let i = 0; i < count; i++) {
    store<u32>(ptr + ((<usize>i) << 2), 0);
  }
}
